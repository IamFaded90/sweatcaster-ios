import Foundation
import Observation
import SwiftUI
import PhoneAgentCore

struct VillageMemorial: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let role: String
    let bornAt: Date?
    let retiredAt: Date
}

/// Local village history is independent of the active bot list, so deleting a bot
/// cannot erase its memorial. Existing bots are treated as founding adults.
@MainActor @Observable final class VillageHistory {
    static let shared = VillageHistory()
    private static let birthsKey = "village.history.births.v1"
    private static let memorialsKey = "village.history.memorials.v1"
    private let defaults: UserDefaults

    private(set) var births: [UUID: Date]
    private(set) var memorials: [VillageMemorial]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        births = (defaults.data(forKey: Self.birthsKey)
            .flatMap { try? JSONDecoder().decode([UUID: Date].self, from: $0) }) ?? [:]
        memorials = (defaults.data(forKey: Self.memorialsKey)
            .flatMap { try? JSONDecoder().decode([VillageMemorial].self, from: $0) }) ?? []
    }

    func created(_ bot: VillageBot, at date: Date = .now) {
        guard births[bot.id] == nil else { return }
        births[bot.id] = date
        persist()
    }

    func retired(_ bot: VillageBot, at date: Date = .now) {
        guard !memorials.contains(where: { $0.id == bot.id }) else { return }
        memorials.append(VillageMemorial(id: bot.id, name: bot.name,
                                          role: bot.specialtyTitle, bornAt: births[bot.id], retiredAt: date))
        persist()
    }

    func restored(_ id: UUID) {
        memorials.removeAll { $0.id == id }
        persist()
    }

    func replace(births: [UUID: Date], memorials: [VillageMemorial]) {
        self.births = births
        self.memorials = memorials
        persist()
    }

    func ageLabel(for id: UUID, now: Date = .now) -> String {
        guard let birth = births[id] else {
            if self === VillageHistory.shared, let founder = SimulationEngine.shared.chronicle.residents[id.uuidString] {
                return founder.age
            }
            return "Voksen · landsbyens første"
        }
        let days = VillageChronicle.Stage.days(from: birth, to: now, calendar: .current)
        return "\(VillageChronicle.Stage(days: days).rawValue) · \(days) " + (days == 1 ? "dag" : "dage")
    }

    func isYoung(_ id: UUID, now: Date = .now) -> Bool {
        guard let birth = births[id] else { return false }
        return VillageChronicle.Stage.days(from: birth, to: now, calendar: .current) < 7
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(births) {
            defaults.set(data, forKey: Self.birthsKey)
        }
        if let data = try? JSONEncoder().encode(memorials) {
            defaults.set(data, forKey: Self.memorialsKey)
        }
    }
}

@MainActor struct VillageOfficeView: View {
    let bots: [VillageLifeBot]
    var onOpenProfile: (VillageLifeBot) -> Void
    var onOpenComputer: (VillageLifeBot) -> Void
    var onCreateBot: () -> Void
    var onOpenCemetery: () -> Void
    var onRetireBot: (VillageLifeBot) -> Void

    @Environment(\.fadedPalette) private var palette
    @State private var search = ""
    @State private var retiringBot: VillageLifeBot?
    @State private var confirmRetirement = false

    @State private var selectedTask: VillageDeskIdentity.TaskTarget?
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    private var accent: Color { palette.isNormal ? palette.lime : palette.iris }

    private func task(for bot: VillageLifeBot) -> AgentRecord? {
        guard let owner = UUID(uuidString: bot.id), !bot.isVillageOnly else { return nil }
        return AgentWorkProjection.latest(owner: owner, tasks: coordinator.records)
    }

    // A village pose (including local practice) is never evidence of a real job.
    private func worker(_ bot: VillageLifeBot, index: Int) -> PixelOfficeWorker {
        let owner = UUID(uuidString: bot.id)
        let job = owner.flatMap { SimulationEngine.shared.activeJobs[$0] }
        let record = task(for: bot)
        var state: PixelOfficeWorker.Status = .idle
        var source = ""
        if job == .running {
            state = .working
            source = "PC"
        } else if let record, record.state != .completed {
            source = record.cloudProvider == nil ? "iPhone" : "Cloud"
            switch record.state {
            case .queued: state = .queued
            case .running: state = record.executing ? .working : .waiting
            case .paused: state = .paused
            case .awaitingApproval: state = .approval
            case .needsHelp: state = .needsHelp
            case .completed: state = .completed
            }
        } else if job == .queued {
            state = .queued
            source = "PC"
        } else if record?.state == .completed {
            state = .completed
        }
        return PixelOfficeWorker(id: bot.id, name: VillageDeskIdentity.title(for: bot, in: bots),
                                 specialty: source, colorIndex: index, status: state)
    }

    private var stations: some View {
        ScrollView {
            PixelOfficeView(workers: bots.enumerated().map { worker($0.element, index: $0.offset) },
                            isVisible: true) { selected in
                if let bot = bots.first(where: { $0.id == selected.id }) { onOpenComputer(bot) }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .navigationTitle("Botkontor")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var filteredBots: [VillageLifeBot] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return bots }
        return bots.filter { $0.displayName.localizedCaseInsensitiveContains(query) ||
                             $0.id.localizedCaseInsensitiveContains(query) ||
                             $0.zoneID.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                NavigationLink { stations } label: { creatorCard }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Åbn botsenes arbejdsstationer")
                AgentRoomShortcut(bots: bots, openProfile: onOpenProfile)
                NavigationLink {
                    VillageHexOffice(bots: bots, openProfile: onOpenProfile,
                                     openComputer: onOpenComputer, openCemetery: onOpenCemetery)
                } label: {
                    Label("Åbn kontorkort", systemImage: "map")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .fadedGlassSurface(radius: FadedRadius.medium)
                }
                NavigationLink {
                    ScannedOfficeRoomsView(bots: bots)
                } label: {
                    Label("Scan og indret mit værelse", systemImage: "viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .fadedGlassSurface(radius: FadedRadius.medium)
                }
                Text("Personlige computere")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                TextField("Find en bot", text: $search)
                    .textInputAutocapitalization(.never)
                    .padding(12)
                    .fadedGlassSurface(radius: FadedRadius.medium)
                HStack(spacing: 10) {
                    Button(action: onCreateBot) {
                        Label("Giv en ny bot liv", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(bots.count >= 10)
                    Button(action: onOpenCemetery) {
                        Label("Kirkegård · \(VillageHistory.shared.memorials.count)", systemImage: "leaf")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .buttonStyle(.plain)
                .fadedGlassSurface(radius: FadedRadius.medium)

                LazyVStack(spacing: 10) {
                    ForEach(filteredBots) { bot in
                        officeBotRow(bot)
                    }
                }
                if filteredBots.isEmpty {
                    Text(bots.isEmpty ? "Opret en bot for at åbne dens computer." : "Ingen bots matcher din søgning.")
                        .foregroundStyle(palette.secondary)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(item: $selectedTask) { target in
            if bots.contains(where: { UUID(uuidString: $0.id) == target.owner }) {
                PhoneAgentTaskDetail(id: target.id, owner: target.owner)
                    .toolbarVisibility(.visible, for: .navigationBar)
            } else {
                ContentUnavailableView("Botten er ikke tilgængelig", systemImage: "lock")
            }
        }
        .navigationTitle("Kontoret")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Slet bot og gem minde?", isPresented: $confirmRetirement,
                            presenting: retiringBot) { bot in
            Button("Slet bot", role: .destructive) { onRetireBot(bot) }
        } message: { bot in
            Text("\(VillageDeskIdentity.title(for: bot, in: bots)) fjernes fra telefonen. Et minde bliver i Kirkegården.")
        }
    }

    private func officeBotRow(_ bot: VillageLifeBot) -> some View {
        let title = VillageDeskIdentity.title(for: bot, in: bots)
        let desk = worker(bot, index: 0)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                let figure = VillageAssets.newArtName(name: bot.displayName, id: bot.id)
                if VillageAssets.image(named: "room-" + figure, subdirectory: "new") != nil {
                    VillagePixelImage(name: "room-" + figure, folder: "new", width: 92, height: 74)
                        .clipShape(.rect(cornerRadius: 10))
                } else {
                    VillageInteriorArtwork(name: "personal-office", label: bot.displayName, residents: [bot])
                        .frame(width: 92, height: 74)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let id = UUID(uuidString: bot.id) {
                        Text(VillageHistory.shared.ageLabel(for: id))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Text(title).font(FadedTypography.section).lineLimit(2)
                    Label(desk.specialty.isEmpty ? desk.status.title : desk.specialty + " · " + desk.status.title,
                          systemImage: desk.status.symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(desk.status.animates ? accent : palette.secondary)
                        .contentTransition(.opacity)
                        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.22), value: desk.status)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button {
                    onOpenProfile(bot)
                } label: {
                    Label("Profil", systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .fadedGlassSurface(radius: FadedRadius.medium)
                .accessibilityLabel("Åbn profil for \(title)")

                Button {
                    onOpenComputer(bot)
                } label: {
                    Label("Computer", systemImage: "desktopcomputer")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .fadedGlassSurface(radius: FadedRadius.medium, tint: accent.opacity(0.12),
                                   border: accent.opacity(0.4))
                .accessibilityLabel("Åbn computer for \(title)")
            }
            if let record = task(for: bot) {
                Button {
                    selectedTask = .init(owner: record.owner, id: record.id)
                } label: {
                    Label(record.state == .completed ? "Seneste opgave" : "Se opgaven", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .fadedGlassSurface(radius: FadedRadius.medium)
                .accessibilityLabel("Se opgaven hos \(title)")
            }
            if UUID(uuidString: bot.id) != nil {
                Button(role: .destructive) {
                    retiringBot = bot
                    confirmRetirement = true
                } label: {
                    Label("Slet bot · til kirkegården", systemImage: "leaf")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .fadedGlassSurface(radius: FadedRadius.card)
        .accessibilityElement(children: .contain)
    }

    private var creatorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 14) {
                if let image = VillageAssets.image(named: "creator", subdirectory: "new") {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 68, height: 68).clipShape(Circle())
                        .accessibilityLabel("Skaberen")
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Dit botkontor").font(.title3.weight(.semibold)).foregroundStyle(palette.text)
                    Text(bots.count == 1 ? "1 bot" : "\(bots.count) bots").font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
            }
            VillageInteriorArtwork(name: "office-slice", label: "Skaberens værksted")
                .frame(height: 180)
            HStack {
                Label("Åbn arbejdsstationer", systemImage: "desktopcomputer")
                Spacer()
                Image(systemName: "chevron.right")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
        }
        .padding(16)
        .fadedGlassSurface(radius: FadedRadius.card)
    }

}

private struct VillageCreationScene: View {
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack {
                Canvas { context, size in
                    func fill(_ points: [CGPoint], _ color: Color) {
                        var path = Path()
                        if let first = points.first {
                            path.move(to: first)
                            for point in points.dropFirst() { path.addLine(to: point) }
                            path.closeSubpath()
                            context.fill(path, with: .color(color))
                        }
                    }
                    let mid = size.width / 2
                    fill([CGPoint(x: mid, y: 18), CGPoint(x: size.width - 10, y: 79),
                          CGPoint(x: mid, y: 144), CGPoint(x: 10, y: 79)],
                         Color(red: 0.19, green: 0.34, blue: 0.36))
                    fill([CGPoint(x: 10, y: 79), CGPoint(x: mid, y: 144),
                          CGPoint(x: mid, y: 159), CGPoint(x: 10, y: 94)],
                         Color(red: 0.10, green: 0.22, blue: 0.27))
                    fill([CGPoint(x: mid, y: 144), CGPoint(x: size.width - 10, y: 79),
                          CGPoint(x: size.width - 10, y: 94), CGPoint(x: mid, y: 159)],
                         Color(red: 0.07, green: 0.18, blue: 0.23))
                    fill([CGPoint(x: mid - 110, y: 74), CGPoint(x: mid - 54, y: 53),
                          CGPoint(x: mid - 16, y: 72), CGPoint(x: mid - 73, y: 94)],
                         Color(red: 0.50, green: 0.37, blue: 0.27))
                    fill([CGPoint(x: mid - 99, y: 72), CGPoint(x: mid - 65, y: 60),
                          CGPoint(x: mid - 45, y: 70), CGPoint(x: mid - 79, y: 83)],
                         Color(red: 0.91, green: 0.84, blue: 0.67))
                    context.stroke(Path(ellipseIn: CGRect(x: mid - 22, y: 77, width: 66, height: 31)),
                                   with: .color(FadedBrand.mint.opacity(0.7)), lineWidth: 2)
                    context.stroke(Path(ellipseIn: CGRect(x: mid - 34, y: 70, width: 90, height: 45)),
                                   with: .color(FadedBrand.mint.opacity(0.3)), lineWidth: 1)
                }
                Image(systemName: "sparkle")
                    .font(.system(size: 22)).foregroundStyle(FadedBrand.mint)
                    .position(x: width / 2 + 10, y: 81)
                if let image = VillageAssets.image(named: "creator", subdirectory: "new") {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 38, height: 38).clipShape(Circle())
                        .overlay(Circle().strokeBorder(FadedBrand.mint, lineWidth: 1))
                        .background(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3).fill(.gray)
                                .frame(width: 47, height: 11).offset(y: 9)
                        }
                        .position(x: width / 2 + 89, y: 80)
                }
            }
        }
        .frame(height: 160)
        .background(Color(red: 0.07, green: 0.16, blue: 0.20), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel("Skaberværkstedet med plads til en ny bot")
    }
}

@MainActor struct VillageCemeteryView: View {
    @Environment(\.fadedPalette) private var palette
    private var memorials: [VillageMemorial] { VillageHistory.shared.memorials }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Alle, du har givet liv, har en plads i landsbyens historie.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
                memorialGarden
                if memorials.isEmpty {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("En stille mindehave").font(.headline)
                            Text("Her kommer en navngiven gravsten, når du sletter en bot i Kontoret.")
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                    }
                }
                ForEach(memorials.reversed()) { memorial in
                    FadedCard {
                        HStack(spacing: 14) {
                            Image(systemName: "leaf.fill")
                                .font(.title2).foregroundStyle(palette.iris)
                                .frame(width: 48, height: 58)
                                .background(palette.raised, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(memorial.name).font(.headline)
                                Text(memorial.role).font(.caption).foregroundStyle(palette.secondary)
                                Text(memorial.bornAt.map {
                                    "\(max(0, Calendar.current.dateComponents([.day], from: $0, to: memorial.retiredAt).day ?? 0)) dage i landsbyen"
                                } ?? "En af landsbyens første")
                                    .font(.caption).foregroundStyle(palette.secondary)
                                Text("Skabt af dig. Husket her.").font(.caption2)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .navigationTitle("Kirkegården")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var memorialGarden: some View {
        VillageInteriorArtwork(name: "cemetery", label: "Kirkegården")
            .frame(height: 230)
        .accessibilityLabel("Mindehave med \(memorials.count) minder")
    }
}

@MainActor struct VillageTaskDeskView: View {
    let bots: [VillageBot]
    let onOpenComputer: (VillageBot) -> Void
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Du skriver. De tager opgaven med sig.")
                    .font(.title3.weight(.semibold))
                Text("Vælg en bot. Opgaven sendes fra bottens egen computer, hvor du også kan følge resultatet og filerne.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
                if !bots.isEmpty {
                    NavigationLink { VillageChiefPlanner(bots: bots) } label: {
                        Label("Planlæg med Chief", systemImage: "crown")
                    }.buttonStyle(FadedButtonStyle(kind: .secondary))
                }
                if bots.isEmpty {
                    FadedEmptyState(icon: "person.2", title: "Ingen bots endnu",
                                    detail: "Opret først en bot i Kontoret.")
                }
                ForEach(bots) { bot in
                    let title = VillageDeskIdentity.title(for: bot, in: bots)
                    Button { onOpenComputer(bot) } label: {
                        FadedCard {
                            HStack(spacing: 12) {
                                VillageBotAvatar(bot: bot, size: 44, radius: 12)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title).font(.headline)
                                    Text(bot.specialtyTitle).font(.caption).foregroundStyle(palette.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right").foregroundStyle(palette.iris)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Åbn opgaver for \(title)")
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .navigationTitle("Opgaver")
        .navigationBarTitleDisplayMode(.inline)
    }
}


struct VillageZoomSlider: View {
    @Binding var zoom: Double

    var body: some View {
        let percentage = zoom.formatted(.percent.precision(.fractionLength(0)))
        HStack(spacing: 12) {
            Text("Zoom").accessibilityHidden(true)
            Slider(value: $zoom, in: VillageCamera.zoomRange)
                .accessibilityLabel("Kortzoom")
                .accessibilityValue(percentage)
            Text(percentage)
                .monospacedDigit()
                .frame(minWidth: 54, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        .frame(minHeight: 44)
    }
}

@MainActor struct VillageSettingsView: View {
    @Binding var lightMode: String
    @Binding var showNames: Bool
    @Binding var reduceMotion: Bool
    @Binding var zoom: Double
    @AppStorage(VillageCamera.Focus.storageKey) private var focus = VillageCamera.Focus.center
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tilpas stemningen og find den visning, der passer dig.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
                FadedCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Stemning").font(.headline)
                        Picker("Lys i landsbyen", selection: $lightMode) {
                            Text("Følg tiden").tag("auto")
                            Text("Daglys").tag("day")
                            Text("Aftenlys").tag("night")
                        }
                        .pickerStyle(.segmented)
                    }
                }
                FadedCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Kort og bevægelse").font(.headline)
                        Toggle("Vis botternes navne på kortet", isOn: $showNames)
                        Toggle("Reducer bevægelse", isOn: $reduceMotion)
                        VStack(alignment: .leading, spacing: 8) {
                            VillageZoomSlider(zoom: $zoom)
                                .onChange(of: zoom) { _, value in
                                    if VillageCamera.clampZoom(value) <= 1.001, focus != .center { focus = .center }
                                }
                            Button("Nulstil zoom og placering") {
                                zoom = 1
                                focus = .center
                            }
                                .frame(minHeight: 44)
                        }
                        Text("Telefonens egen indstilling for reduceret bevægelse gælder også.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                FadedCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Lyd i landsbyen").font(.headline)
                        Text("Tryk på højttaleren ved en agent i et rum for at høre dens status. I stereo følger stemmen figurens placering.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .navigationTitle("Indstillinger")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Use short IDs only as visible disambiguation. Routing uses the full UUID pair.
enum VillageDeskIdentity {
    struct TaskTarget: Hashable {
        let owner: UUID
        let id: UUID
    }

    static func selection(_ selected: UUID?, in roster: [VillageBot]) -> VillageBot? {
        guard let id = selected ?? roster.first?.id else { return nil }
        return profile(id, in: roster)
    }

    static func profile(_ id: UUID, in roster: [VillageBot]) -> VillageBot? {
        let matches = roster.filter { $0.id == id }
        return matches.count == 1 ? matches.first : nil
    }

    static func workers(_ residents: [VillageLifeBot], in roster: [VillageBot]) -> [VillageLifeBot] {
        residents.filter { bot in
            guard let id = UUID(uuidString: bot.id) else { return false }
            return profile(id, in: roster) != nil
        }
    }

    static func title(for bot: VillageBot, in roster: [VillageBot]) -> String {
        title(name: bot.name, id: bot.id.uuidString, roster: roster.map { ($0.name, $0.id.uuidString) })
    }

    static func title(for bot: VillageLifeBot, in roster: [VillageLifeBot]) -> String {
        title(name: bot.displayName, id: bot.id, roster: roster.map { ($0.displayName, $0.id) })
    }

    private static func title(name: String, id: String, roster: [(String, String)]) -> String {
        let others = roster.filter { $0.1 != id && $0.0.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard !others.isEmpty else { return name }
        let prefix = String(id.prefix(6))
        return name + " · " + (others.contains { $0.1.hasPrefix(prefix) } ? id : prefix)
    }
}
