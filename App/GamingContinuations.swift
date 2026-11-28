import SwiftUI

struct GamingContinuations: View {
    @ObservedObject private var arcade = ArcadeLibrary.shared
    @ObservedObject private var clips = GamingClipLibrary.shared
    @State private var playing: ArcadeGame?
    @State private var editing: GamingClip?
    @State private var chat: GamingClip?
    @State private var notice: String?
    private var recentGames: [ArcadeGame] {
        arcade.games.filter { $0.lastPlayed != nil }.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !recentGames.isEmpty {
                Text("Spil videre").font(.headline)
                ForEach(recentGames.prefix(3)) { game in
                    Button {
                        guard FileManager.default.fileExists(atPath: ArcadeStorage.shared.rom(game).path) else { notice = "Spilfilen mangler. Åbn Arkade, og importér spillet igen."; return }
                        playing = game
                        Task { await arcade.played(game) }
                    } label: {
                        card(game.title, detail: hasSave(game) ? "\(game.system.title) · fortsæt fra gemt position" : "\(game.system.title) · åbn spillet", icon: "gamecontroller.fill")
                    }.buttonStyle(.plain)
                }
            }
            if !clips.clips.isEmpty {
                Text("Dine seneste klip").font(.headline)
                ForEach(clips.clips.prefix(3)) { clip in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            guard FileManager.default.fileExists(atPath: GamingClipStorage.shared.original(clip).path) else { notice = "Klipfilen mangler. Åbn Klip for at importere den igen."; return }
                            editing = clip
                        } label: {
                            card(clip.title, detail: "Åbn dit gemte projekt · \(Int(clip.duration)) sek.", icon: "film.stack")
                        }.buttonStyle(.plain)
                        Button("Ret i chat", systemImage: "bubble.left.and.text.bubble.right") { chat = clip }
                            .frame(minHeight: 44).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
        }
        .task { await arcade.refresh(); await clips.refresh() }
        .fullScreenCover(item: $playing) { game in ArcadePlaySession(game: game) { playing = nil } }
        .fullScreenCover(item: $editing) { GamingClipEditor(clip: $0) }
        .sheet(item: $chat) { GamingClipChat(clip: $0) }
    }
    private func hasSave(_ game: ArcadeGame) -> Bool {
        FileManager.default.fileExists(atPath: ArcadeStorage.shared.directory(game).appendingPathComponent("resume.state").path)
    }
    private func card(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(.blue).frame(width: 38)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading).fadedGlassSurface(radius: 20)
    }
}
