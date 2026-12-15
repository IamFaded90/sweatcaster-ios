import AVFAudio
import SwiftUI

@MainActor struct VillageSpeakingRoom: View {
    let artwork: String
    let zone: VillageZoneID
    let residents: [VillageLifeBot]
    let animated: Bool
    var artworkAspectRatio: CGFloat? = nil
    @Environment(\.villagePlannerAPI) private var api
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @StateObject private var player = ChristelPlayer()
    @State private var selectedID: String?
    @State private var notice: String?

    private var activeID: String? { player.playing || player.loading ? selectedID : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VillageInteriorArtwork(name: artwork, label: zone.title, residents: residents, animateResidents: animated,
                                   speakingID: activeID, onHear: hear, onMoveSpeaker: { id, pan in
                if activeID == id { player.updatePan(pan) }
            }, ambienceScene: VillageAmbience.zone(zone.rawValue), showNames: true)
            .aspectRatio(artworkAspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            if let message = notice ?? player.notice {
                Text(message).font(.footnote).foregroundStyle(palette.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .onDisappear { player.stop() }
        .modifier(VillageAmbienceLifecycle(scene: VillageAmbience.zone(zone.rawValue)))
        .onChange(of: phase) { _, next in if next != .active { player.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if (event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                player.stop()
            }
        }
        .onChange(of: residents.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { player.stop() }
        }
    }

    private func hear(_ bot: VillageLifeBot, pan: Float) {
        let stopping = activeID == bot.id
        player.stop()
        notice = nil
        guard !stopping else { return }
        let id = UUID(uuidString: bot.id)
        guard let profiles = try? MigratedAppData.shared.loadBots().get() else {
            notice = "Agentens stemmevalg kunne ikke læses. Prøv igen."
            return
        }
        let profile = profiles.first { $0.id == id }
            ?? (id == VillageBot.lumiID ? VillageBot.lumi() : nil)
        let identifier = profile.map { AgentVoiceSelection.identifier(for: $0) } ?? "da-DK"
        selectedID = bot.id
        if let local = DownloadedAgentVoice.selected(identifier) {
            player.playDownloaded(text: line(bot, language: "da-DK"), voice: local, agentID: id, rate: profile?.voiceRate ?? 1, pan: pan)
        } else if let voice = AgentPCVoice(rawValue: identifier), let id {
            guard let api else { notice = "Forbind PC’en for at høre agentens valgte stemme."; return }
            player.playAgentVoice(text: line(bot, language: voice.language), voice: voice, agentID: id, pc: api, pan: pan)
        } else {
            let language = identifier.hasPrefix("en-") ? identifier : "da-DK"
            guard let voice = AgentVoiceSelection.resolve(identifier: identifier, language: language) else {
                notice = AgentVoiceSelection.unavailable
                return
            }
            let utterance = LocalSpeechVoice.utterance(line(bot, language: voice.language), voice: voice, rate: profile?.voiceRate ?? 1)
            player.playRoomVoice(utterance, agentID: id, pan: pan)
        }
    }

    private func line(_ bot: VillageLifeBot, language: String) -> String {
        guard language.hasPrefix("en") else { return VillageCopy.speech(bot.speechHint) ?? bot.poseLabel }
        switch bot.activity {
        case .idle: return bot.pcJobQueued ? "I'm waiting for a task." : "I'm ready."
        case .walk: return "I'm on my way."
        case .work: return bot.localPractice ? "I'm practising." : "I'm working."
        case .talk: return "I'm having a chat."
        case .rest: return "I'm taking a break."
        case .sleep: return "I'm asleep."
        }
    }
}

@MainActor struct VillageRoomActivities: View {
    let residents: [VillageLifeBot]
    @Environment(\.villagePlannerAPI) private var api
    @Environment(\.scenePhase) private var phase
    @State private var items: [Item] = []
    @State private var profiles: [VillageBot] = []
    @State private var selected: VillageSurprise?
    @State private var creating: VillageBot?
    @State private var refresh = 0
    @State private var notice: String?

    private struct Item: Identifiable {
        let owner: String
        let job: VillageSurprise
        var id: UUID { job.id }
    }

    private var owners: [VillageBot] {
        let ids = Set(residents.compactMap { UUID(uuidString: $0.id) })
        return profiles.filter { ids.contains($0.id) }
    }
    private var requestID: String {
        let ids = residents.map(\.id).sorted().joined(separator: ",")
        return "\(phase == .active):\(api?.queueTargetID ?? ""):\(refresh):\(ids)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !items.isEmpty {
                Text("Prøv det, vi har lavet").font(.headline)
                ForEach(items) { item in
                    Button { selected = item.job } label: {
                        FadedCard {
                            HStack(spacing: 12) {
                                Image(systemName: item.job.state == "ready" ? "sparkles" : "wrench.and.screwdriver")
                                    .font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.job.title).font(.headline)
                                    Text(item.owner + " · " + item.job.stateTitle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }
            if let owner = owners.first, api != nil {
                FadedSecondaryButton("Bed " + owner.name + " skabe noget til rummet", icon: "sparkles") { creating = owner }
            }
            if api == nil && !owners.isEmpty {
                Text("Forbind din PC for at hente agenternes nye aktiviteter.").font(.caption).foregroundStyle(.secondary)
            }
            if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: requestID) {
            guard phase == .active else { return }
            await load()
        }
        .sheet(item: $selected, onDismiss: { refresh += 1 }) { job in
            if let api { VillageSurpriseDetails(api: api, job: job) }
        }
        .sheet(item: $creating, onDismiss: { refresh += 1 }) { owner in
            VillageSurprisesView(api: api, bot: owner)
        }
    }

    private func load() async {
        profiles = (try? MigratedAppData.shared.loadBots().get()) ?? []
        notice = nil
        guard let api else { items = []; return }
        let currentOwners = owners
        items.removeAll { item in !currentOwners.contains { $0.id == item.job.botID } }
        var found: [Item] = []
        do {
            for owner in currentOwners {
                try Task.checkCancellation()
                let result = try await VillageSurprise.list(api: api, botID: owner.id)
                found.append(contentsOf: result.filter { ["ready", "kept"].contains($0.state) }.map {
                    Item(owner: owner.name, job: $0)
                })
            }
            items = found
            notice = nil
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            items = []
            notice = (error as? APIError)?.title ?? "Aktiviteterne kunne ikke hentes fra PC’en."
        }
    }
}
