import AVKit
import SwiftUI

struct GamingClipChat: View {
    let clip: GamingClip
    var initialInstruction = ""
    var comparisonClip: GamingClip? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var editor = GamingClipRevision()
    @StateObject private var audio = GamingSoundtrack()
    @State private var dictation = ChatDictation()
    @State private var player: AVPlayer?
    @State private var listening: Task<Void, Never>?
    @State private var playsOriginal = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(clip.title).font(.title2.bold())
                    Text("Beskriv klipning, slowmotion i slutningen eller lyd. Agenten arbejder på din iPhone og viser resultatet før gemning.").foregroundStyle(.secondary)
                    if let player { VideoPlayer(player: player).frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 18)) }
                    if comparisonClip != nil || clip.edited != nil {
                        HStack {
                            Button("Før ændringen", systemImage: "film") {
                                let url = comparisonClip.flatMap { $0.id != clip.id ? GamingClipStorage.shared.playback($0) : nil }
                                    ?? GamingClipStorage.shared.original(clip)
                                player?.pause(); player = AVPlayer(url: url); playsOriginal = true
                            }
                            Button("Nyeste version", systemImage: "film.stack") {
                                player?.pause(); player = AVPlayer(url: GamingClipStorage.shared.playback(editor.saved ?? clip)); playsOriginal = false
                            }
                        }.buttonStyle(.bordered).disabled(editor.busy)
                        Text(playsOriginal ? "Viser klippet før ændringen" : "Viser nyeste gemte version").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(editor.history.enumerated()), id: \.offset) { _, message in
                        Text(message).padding(14).frame(maxWidth: .infinity, alignment: .leading).fadedGlassSurface(radius: 18)
                    }
                    TextField("Fx fjern de første 5 sekunder og gør de sidste 3 langsomme", text: $editor.draft, axis: .vertical)
                        .lineLimit(2...5).padding(14).fadedGlassSurface(radius: 18).disabled(editor.busy)
                    HStack {
                        Button(dictation.microphoneLabel, systemImage: dictation.active ? "stop.circle" : "mic") {
                            if dictation.active { dictation.finishInput() }
                            else {
                                player?.pause(); audio.stopPreview()
                                listening = Task { await dictation.startInChat(draft: { editor.draft }, update: { editor.draft = $0 }) }
                            }
                        }.disabled(editor.busy || audio.busy || audio.recording)
                        Spacer()
                        Button("Lav forslag", systemImage: "arrow.up") {
                            player?.pause(); audio.stopPreview(); editor.propose(for: clip, soundtrack: audio)
                        }.buttonStyle(.borderedProminent).disabled(editor.busy || audio.busy || audio.recording || dictation.active || editor.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let problem = dictation.problem { Text(problem).font(.caption) }
                    if let status = dictation.offlineStatus { Text(status).font(.caption) }
                    if let plan = editor.plan {
                        Text(plan.summary).font(.callout.bold())
                        Toggle("Brug den valgte musik", isOn: Binding(get: { editor.plan?.useMusic ?? false }, set: { editor.useMusic($0) })).disabled(editor.busy)
                        DisclosureGroup("Musik og speak") { GamingSoundtrackView(audio: audio) }.disabled(editor.busy || dictation.active)
                        if editor.busy {
                            if let progress = editor.fraction { ProgressView(value: progress) }
                            else { ProgressView() }
                        }
                        Button("Lav forhåndsvisning", systemImage: "play.rectangle") {
                            player?.pause(); audio.stopPreview(); editor.render(clip: clip, mix: audio.mix)
                        }.buttonStyle(.borderedProminent).disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                    }
                    if editor.busy { Button("Stop", role: .destructive) { editor.cancel() } }
                    if !editor.status.isEmpty { Text(editor.status).font(.callout) }
                    if !editor.visualReview.isEmpty { Text(editor.visualReview).font(.footnote).textSelection(.enabled) }
                    if editor.preview != nil && editor.saved == nil {
                        Button("Gem som ny version", systemImage: "square.and.arrow.down") { editor.save(clip: clip) }.disabled(editor.busy)
                        Button("Fortryd forhåndsvisning", role: .destructive) { player?.pause(); editor.discardPreview() }.disabled(editor.busy)
                    }
                    if let saved = editor.saved { ShareLink(item: GamingClipStorage.shared.playback(saved)) { Label("Del den nye version", systemImage: "square.and.arrow.up") } }
                }.padding(FadedSpacing.edge)
            }.background { FadedBackground() }
                .navigationTitle("Ret klippet i chat").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { editor.cancel(); dismiss() } } }
        }
        .onAppear {
            player = AVPlayer(url: GamingClipStorage.shared.playback(clip))
            if !initialInstruction.isEmpty, editor.draft.isEmpty, editor.history.isEmpty {
                editor.draft = initialInstruction; editor.propose(for: clip, soundtrack: audio)
            }
            AssistantContextStore.shared.publish(.init(id: "clip:" + clip.id.uuidString, kind: .clip, title: clip.title,
                fields: [.init(name: "duration", value: String(clip.duration))]))
        }
        .onChange(of: editor.preview) { _, url in
            player?.pause(); player = AVPlayer(url: url ?? GamingClipStorage.shared.playback(clip))
        }
        .onChange(of: editor.saved?.id) { _, _ in
            if let saved = editor.saved {
                AssistantContextStore.shared.publish(.init(id: "clip:" + saved.id.uuidString, kind: .clip, title: saved.title,
                    fields: [.init(name: "duration", value: String(saved.duration))]))
            }
        }
        .onChange(of: audio.mix) { _, value in editor.updateAudio(value) }
        .onChange(of: phase) { _, value in if value == .background { editor.cancel(); dictation.stop(); player?.pause(); audio.leave() } }
        .onDisappear { editor.cancel(); listening?.cancel(); dictation.stop(); player?.pause(); audio.leave() }
    }
}
