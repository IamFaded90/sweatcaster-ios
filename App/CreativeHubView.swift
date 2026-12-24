import SwiftUI
import UIKit

@MainActor struct CreativeHubView: View {
    @State private var bots: [VillageBot] = []
    @State private var projects: [CreativeProject] = []
    @State private var notice: String?
    @State private var pendingDelete: CreativeProject?
    @Environment(\.dismiss) private var dismiss
    private let storage = CreativeProject.Store()
    var body: some View {
        NavigationStack {
            List {
                Section("Start med en agent") {
                    ForEach(bots) { bot in
                        NavigationLink { CreativeProjectView(bot: bot, model: model(bot.id)) } label: {
                            HStack(spacing: 12) { VillageBotAvatar(bot: bot, size: 46, radius: 14); Text(bot.name).font(.headline) }.frame(minHeight: 52)
                        }
                    }
                    if bots.isEmpty { Text("Opret en agent under Agenter først, så kan I skabe noget sammen her.").foregroundStyle(.secondary) }
                }.museRowSurface()
                Section("Dine kreative forløb") {
                    ForEach(projects) { project in
                        NavigationLink { CreativeProjectView(bot: owner(project), model: model(project.botID), initial: project) } label: {
                            HStack(spacing: 12) {
                                CreativeProjectThumbnail(project: project)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(project.title.isEmpty ? project.kind.rawValue : project.title)
                                    Text(mediaLine(project)).font(.caption).foregroundStyle(.secondary)
                                    Text(project.updated.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(minHeight: 52)
                        }
                        .accessibilityLabel(project.title.isEmpty ? project.kind.rawValue : project.title)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Slet forløb", role: .destructive) { pendingDelete = project }
                        }
                    }
                }.museRowSurface()
                if let notice { Text(notice).museRowSurface() }
            }.musePageSurface().navigationTitle("Skab noget sammen")
                .toolbar { Button("Luk") { dismiss() } }
                .confirmationDialog("Slet dette kreative forløb?", isPresented: Binding(
                    get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
                ), titleVisibility: .visible, presenting: pendingDelete) { item in
                    Button("Slet tekst, lyd og PDF", role: .destructive) { delete(item) }
                    Button("Behold", role: .cancel) { }
                } message: { _ in
                    Text("Forløbets tekst, lyd og PDF slettes. Billeder, en tekstkopi i Mine projekter og et gemt agentrum har deres egne sletknapper.")
                }
                .onAppear {
                    bots = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
                    do { projects = try CreativeProject.Store().list().filter { $0.botID != VillageBot.lumiID } }
                    catch { notice = "Nogle forløb kunne ikke læses. De er ikke ændret." }
                }
        }
    }
    private func model(_ id: UUID) -> String { UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(id)) ?? "apple" }
    private func owner(_ project: CreativeProject) -> VillageBot {
        bots.first { $0.id == project.botID } ?? VillageBot(id: project.botID, name: "Tidligere agent")
    }
    /// Kind plus the media the project actually holds; nothing is shown for absent media.
    private func mediaLine(_ project: CreativeProject) -> String {
        var parts = [project.kind.rawValue]
        if project.imageName != nil { parts.append("Billede") }
        if project.hasVoice { parts.append("Lyd") }
        if project.hasPDF { parts.append("PDF") }
        return parts.joined(separator: " · ")
    }
    private func delete(_ project: CreativeProject) {
        do {
            try storage.remove(project.id)
            projects.removeAll { $0.id == project.id }
        } catch { notice = "Forløbet kunne ikke slettes." }
    }
}

/// The project's own saved image as a small thumbnail, reusing the studio
/// gallery cache. Projects without an image show their kind's symbol instead.
@MainActor private struct CreativeProjectThumbnail: View {
    let project: CreativeProject
    @State private var image: UIImage?

    private var file: URL? { project.imageName.flatMap(StudioImageFiles.savedImage) }
    private var symbol: String {
        switch project.kind {
        case .invitation: "envelope"
        case .poster: "photo"
        case .room: "house.lodge"
        case .story: "book"
        }
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol).foregroundStyle(.secondary)
            }
        }
        .frame(width: 52, height: 52)
        .background(Color.secondary.opacity(0.12))
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityHidden(true)
        .task(id: file) {
            image = nil
            guard let file else { return }
            let cached = await StudioGalleryThumbnailCache.shared.image(for: file, in: StudioImageFiles.library)
            guard !Task.isCancelled else { return }
            image = cached.map { UIImage(cgImage: $0) }
        }
    }
}
