import SwiftUI

extension VillageZoneID {
    // The garden is the sleeping corner's existing community project, not a fifth room.
    var placeTitle: String { self == .sleep ? "Haven · \(title)" : title }
}

@MainActor struct VillageBuildingRoomView: View {
    @Binding var zone: VillageZoneID
    @ObservedObject var life: VillageLifeSimulator
    let onOpenProfile: (VillageLifeBot) -> Void
    let onOpenComputer: (VillageLifeBot) -> Void
    let visitingProject: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.dismiss) private var dismiss
    @Environment(\.villagePlannerAPI) private var plannerAPI
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @ObservedObject private var ambience = VillageAmbienceHub.shared
    @State private var detailsVisible = false
    @State private var entered = false
    @State private var adjustingAmbience = false
    @State private var movingForward = true

    private var animated: Bool { !life.paused && !reduceMotion && !calmMotion }
    private var scene: String { VillageAmbience.zone(zone.rawValue) }
    private var roomOrder: [VillageZoneID] { [.cafe, .research, .video, .sleep] }

    private var artworkAspectRatio: CGFloat {
        let custom = life.isDemoClock ? nil : ambience.image(scene)
        guard let size = (custom ?? VillageProductionArt.image(imageName))?.size,
              size.width > 0, size.height > 0 else { return 1 }
        return size.width / size.height
    }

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
        VStack(spacing: 4) {
            roomHeader
            GeometryReader { area in
                let wide = area.size.width > area.size.height
                let split = wide ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
                split {
                    VStack(spacing: 6) {
                        ZStack {
                            roomScene
                                .id(zone)
                                .transition(roomTransition)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        roomControls
                    }
                    if detailsVisible {
                        roomDetails
                            .id(zone)
                            .frame(width: wide ? area.size.width * 0.46 : nil,
                                   height: wide ? nil : area.size.height * 0.47)
                    }
                }
            }
        }
        .padding(.bottom, 6)
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onAppear {
            guard !entered else { return }
            entered = true
            detailsVisible = zone == .sleep || visitingProject
        }
        .accessibilityAction(.escape) {
            if detailsVisible { detailsVisible = false } else { dismiss() }
        }
        .sheet(isPresented: $adjustingAmbience) {
            VillageAmbienceView(scene: scene, title: zone.title)
        }
    }

    private var roomHeader: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Label("Tilbage", systemImage: "chevron.left")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .fadedGlassSurface(tint: palette.card)
            }
            .accessibilityLabel("Tilbage")
            Spacer(minLength: 0)
            Menu {
                ForEach(roomOrder, id: \.self) { place in
                    Button { select(place, forward: true) } label: {
                        if place == zone { Label(place.placeTitle, systemImage: "checkmark") }
                        else { Text(place.placeTitle) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(zone.placeTitle).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Vælg rum")
            .accessibilityValue(zone.placeTitle)
            Spacer(minLength: 0)
            if life.isDemoClock {
                Text("Demo").font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Button { adjustingAmbience = true } label: {
                    Image(systemName: "sun.haze.fill")
                        .frame(width: 44, height: 44)
                        .fadedGlassSurface(tint: palette.card)
                }
                .accessibilityLabel("Lys, lyd og stemning")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }

    @ViewBuilder private var roomScene: some View {
        if life.isDemoClock {
            VillageInteriorArtwork(name: imageName, label: zone.title, residents: residents,
                                   animateResidents: animated, showNames: true)
                .aspectRatio(artworkAspectRatio, contentMode: .fit)
        } else {
            VillageSpeakingRoom(artwork: imageName, zone: zone, residents: residents,
                                animated: animated, artworkAspectRatio: artworkAspectRatio)
        }
    }

    private var roomTransition: AnyTransition {
        guard animated else { return .identity }
        return .asymmetric(insertion: .move(edge: movingForward ? .trailing : .leading),
                           removal: .move(edge: movingForward ? .leading : .trailing))
    }

    private func select(_ place: VillageZoneID, forward: Bool) {
        guard place != zone else { return }
        movingForward = forward
        withAnimation(animated ? .easeInOut(duration: 0.23) : nil) {
            zone = place
            if place == .sleep { detailsVisible = true }
        }
    }

    private func neighbour(_ offset: Int) -> VillageZoneID {
        let index = roomOrder.firstIndex(of: zone) ?? 0
        return roomOrder[(index + offset + roomOrder.count) % roomOrder.count]
    }

    private func changeRoom(forward: Bool) -> some View {
        let place = neighbour(forward ? 1 : -1)
        return Button { select(place, forward: forward) } label: {
            HStack(spacing: 5) {
                if !forward { Image(systemName: "chevron.left") }
                ViewThatFits(in: .horizontal) {
                    Text(place == .sleep ? "Haven" : place.title).font(.caption.bold()).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                if forward { Image(systemName: "chevron.right") }
            }
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
            .fadedGlassSurface(tint: palette.card)
        }
        .accessibilityLabel((forward ? "Næste rum, " : "Forrige rum, ") + place.placeTitle)
    }

    private var roomControls: some View {
        HStack(spacing: 8) {
            changeRoom(forward: false)
            Button {
                withAnimation(animated ? .easeInOut(duration: 0.2) : nil) { detailsVisible.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: detailsVisible ? "xmark" : "person.2.fill")
                    Text(detailsVisible ? "Luk" : "Her · \(residents.count)")
                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 48)
                .contentShape(Rectangle())
                .fadedGlassSurface(tint: palette.card)
            }
            .accessibilityLabel(detailsVisible ? "Luk rumdetaljer" : "Beboere, aktiviteter og værker")
            .accessibilityValue("\(residents.count) her, \(incoming.count) på vej")
            changeRoom(forward: true)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }

    private var roomDetails: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                localStory
                if zone != .sleep { Text(description).font(.subheadline).foregroundStyle(palette.secondary) }
                Text("Her lige nu").font(.headline)
                if residents.isEmpty {
                    FadedCard {
                        Text("Ingen bot er her lige nu.").font(.subheadline)
                            .foregroundStyle(palette.secondary)
                    }
                }
                ForEach(residents) { bot in
                    residentRow(bot, status: life.planDescription(for: bot))
                    if !life.isDemoClock && !bot.isVillageOnly {
                        Button("Åbn computer · " + VillageChronicle.name(bot, among: life.bots),
                               systemImage: "laptopcomputer") { onOpenComputer(bot) }.frame(minHeight: 44)
                    }
                }
                if !life.isDemoClock {
                    VillageRoomActivities(residents: residents)
                        .id(plannerAPI?.queueTargetID)
                    RoomWorksPanel(scene: scene)
                }
                if !incoming.isEmpty {
                    Text("På vej hertil").font(.headline)
                    ForEach(incoming) { bot in residentRow(bot, status: life.planDescription(for: bot)) }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(palette.card, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var localStory: some View {
        let book = life.chronicle
        let latest = book.moments.first { $0.place == zone }
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(life.isDemoClock ? "Demo · simuleret liv" : "Landsbyliv · simuleret")
                    .font(.caption.bold()).foregroundStyle(palette.secondary)
                let steps = book.steps(zone)
                let total = VillageChronicle.projectSteps
                Label(VillageChronicle.project(zone), systemImage: zone == .sleep ? "leaf.fill" : "hammer.fill").font(.headline)
                ProgressView(value: Double(steps), total: Double(total))
                    .tint(palette.cyan).accessibilityLabel("Projektets udvikling")
                Text("\(steps) af \(total) trin").font(.caption.monospacedDigit())
                if zone == .sleep {
                    Text(book.complete(.sleep) ? "Et hvil giver nu ekstra energi." :
                         "Når beboerne hviler i sovekrogen, vokser haven.").font(.subheadline)
                }
                if let custom = book.tradition(at: zone) {
                    VillageTraditionStatus(custom: custom, elapsed: book.elapsed, paused: life.paused)
                } else if let ballot = book.ballot(zone) {
                    Label("Afstemning om " + VillageChronicle.project(zone), systemImage: "person.3")
                        .font(.subheadline.bold())
                    Text("Udstilling · \(ballot.community)   Undervisning · \(ballot.classroom)").font(.caption)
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
