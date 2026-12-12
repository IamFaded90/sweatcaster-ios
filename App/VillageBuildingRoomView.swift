import SwiftUI

@MainActor struct VillageBuildingRoomView: View {
    let zone: VillageZoneID
    @ObservedObject var life: VillageLifeSimulator
    let onOpenProfile: (VillageLifeBot) -> Void
    var onOpenComputer: (VillageLifeBot) -> Void = { _ in }
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var imageName: String {
        switch zone {
        case .research: "room-research-lab"
        case .video: "room-media-studio"
        case .cafe: "room-cafe"
        case .sleep: "room-sleeping-corner"
        }
    }

    private var description: String {
        switch zone {
        case .research: "Bøger, noter og computere til fordybelse."
        case .video: "Farver, skitser og et stort arbejdsbord."
        case .cafe: "Sofaer, kaffe og et bord til samtaler."
        case .sleep: "Senge, planter og dæmpet aftenlys."
        }
    }

    private var residents: [VillageLifeBot] {
        life.bots.filter { $0.zoneID == zone && $0.destinationZoneID == nil }
    }

    private var incoming: [VillageLifeBot] {
        life.bots.filter { $0.zoneID != zone && $0.destinationZoneID == zone }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(description).font(.subheadline).foregroundStyle(palette.secondary)
                if life.isDemoClock {
                    VillageInteriorArtwork(name: imageName, label: zone.title, residents: residents,
                                           animateResidents: !life.paused && !reduceMotion, showNames: true)
                        .frame(height: 300).frame(maxWidth: .infinity)
                } else {
                    VillageAmbienceButton(scene: VillageAmbience.zone(zone.rawValue), title: zone.title)
                    VillageSpeakingRoom(artwork: imageName, zone: zone, residents: residents, animated: !life.paused && !reduceMotion)
                    RoomWorksPanel(scene: VillageAmbience.zone(zone.rawValue))
                }
                localStory
                Text("Her lige nu").font(.headline)
                if residents.isEmpty {
                    FadedCard {
                        Text("Ingen bot er her lige nu.").font(.subheadline)
                            .foregroundStyle(palette.secondary)
                    }
                }
                ForEach(residents) { bot in
                    residentRow(bot, status: life.planDescription(for: bot))
                    if !life.isDemoClock {
                        Button("Åbn computer · " + VillageChronicle.name(bot, among: life.bots),
                               systemImage: "laptopcomputer") { onOpenComputer(bot) }.frame(minHeight: 44)
                    }
                }
                if !life.isDemoClock { VillageRoomActivities(residents: residents) }
                if !incoming.isEmpty {
                    Text("På vej hertil").font(.headline)
                    ForEach(incoming) { bot in residentRow(bot, status: life.planDescription(for: bot)) }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .navigationTitle(zone.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var localStory: some View {
        let book = life.chronicle
        let latest = book.moments.first { $0.place == zone }
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(life.isDemoClock ? "Demo · simuleret liv" : "Landsbyliv · simuleret")
                    .font(.caption.bold()).foregroundStyle(palette.secondary)
                if let custom = book.tradition(at: zone) {
                    VillageTraditionStatus(custom: custom, elapsed: book.elapsed, paused: life.paused)
                } else if let ballot = book.ballot(zone) {
                    Label("Afstemning om " + VillageChronicle.project(zone), systemImage: "person.3")
                        .font(.subheadline.bold())
                    Text("Udstilling · \(ballot.community)   Undervisning · \(ballot.classroom)").font(.caption)
                } else {
                    Text(VillageChronicle.project(zone)).font(.headline)
                    ProgressView(value: Double(book.steps(zone)), total: Double(VillageChronicle.projectSteps))
                        .accessibilityLabel("Fælles projekt")
                }
                if book.gatheringActive(zone) {
                    Label(VillageChronicle.Gathering.title(zone), systemImage: "gift.fill").font(.subheadline)
                }
                if let latest {
                    Divider()
                    Text(latest.description(in: life.bots)).font(.subheadline)
                    if let outcome = latest.outcome { Text(outcome).font(.caption) }
                    Text(latest.date, style: .relative).font(.caption).foregroundStyle(palette.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func residentRow(_ bot: VillageLifeBot, status: String) -> some View {
        Button { onOpenProfile(bot) } label: {
            FadedCard {
                HStack(spacing: 12) {
                    VillageBotSprite(bot: bot, size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(VillageChronicle.name(bot, among: life.bots)).font(.headline)
                        if let resident = life.chronicle.residents[bot.id] {
                            Text(resident.age).font(.caption).foregroundStyle(palette.secondary)
                            if let gift = resident.activeGift { Label(gift.title, systemImage: gift.symbol).font(.caption.bold()) }
                        }
                        Text(status).font(.caption).foregroundStyle(palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                }
                .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Åbn profil for " + VillageChronicle.name(bot, among: life.bots))
        .accessibilityValue(status)
    }
}
