import SwiftUI
import UIKit


/// Small, original map ornaments. They follow the same image transform as the
/// buildings (including pan and zoom). No new textures, display links or timers.
private struct VillageCommonsArt: View {
    let book: VillageChronicle
    let night: Bool
    var body: some View {
        Canvas { canvas, size in
            let rect = VillageMapLayout.imageRect(in: size)
            let pixel = rect.width / 185
            guard pixel > 0 else { return }
            func stamp(_ pattern: [String], x: CGFloat, y: CGFloat) {
                let origin = VillageMapLayout.point(CGPoint(x: x, y: y), in: size)
                let colors: [Character: Color] = [
                    "#": Color(red: 0.08, green: 0.12, blue: 0.16),
                    "b": Color(red: 0.49, green: 0.24, blue: 0.13),
                    "w": Color(red: 0.94, green: 0.67, blue: 0.33),
                    "l": Color(red: 0.56, green: 0.8, blue: 0.19),
                    "g": Color(red: 0.1, green: 0.4, blue: 0.2),
                    "r": Color(red: 0.98, green: 0.36, blue: 0.46),
                    "s": Color(red: 0.54, green: 0.78, blue: 1),
                    "y": Color(red: 1, green: 0.92, blue: 0.56), "o": .white
                ]
                let left = origin.x - CGFloat(pattern.first?.count ?? 0) * pixel / 2
                let top = origin.y - CGFloat(pattern.count) * pixel
                for (line, row) in pattern.enumerated() {
                    for (column, part) in row.enumerated() {
                        guard let color = colors[part] else { continue }
                        let tile = CGRect(x: left + CGFloat(column) * pixel, y: top + CGFloat(line) * pixel,
                                          width: pixel + 0.2, height: pixel + 0.2)
                        let glow = part == "y" || part == "o"
                        canvas.fill(Path(tile), with: .color(color.opacity(night && !glow ? 0.72 : 1)))
                    }
                }
            }
            if book.complete(.research) {
                stamp(["...##.....", "..#ww#....", ".#wwww#...", "#wwwwww#..", "#bbbbbb#..", ".#rsys#...", ".#rrys#...", ".#wwww#...", "...#b#....", "..##b##..."], x: 0.084, y: 0.175)
            }
            if book.complete(.video) {
                stamp(["#############", "#sssssssssss#", "#ssoosssssys#", "#sssssssssss#", "#sssggssggss#", "#sggllggllgg#", "#############", ".#b#.....#b#.", ".###.....###."], x: 0.884, y: 0.195)
            }
            if book.complete(.cafe) || book.feastActive {
                stamp(["..o...oyo...", ".#ywwwrrww#.", "#wwoywwywww#", "#rrrrrrrrrr#", ".#b#....#b#.", ".###....###."], x: 0.084, y: 0.661)
            }
            for i in 0..<book.steps(.sleep) {
                let xx = CGFloat(i) * 0.022 + 0.035
                let yy = 0.396 + CGFloat(i % 2) * 0.006
                stamp(["..y..", ".yoy.", "..g.l", ".lgg.", "..g.."], x: xx, y: yy)
            }
            if book.feastActive {
                stamp(["#...........#", ".##.......##.", ".rr###.###yy.", "..r.ss#rr.y..", ".....sy.r...."], x: 0.23, y: 0.206)
                stamp(["#...........#", ".##.......##.", ".yy###.###ss.", "..y.rr#yy.s..", ".....ry.y...."], x: 0.764, y: 0.205)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor struct VillageMapView: View {
    @Environment(\.fadedPalette) private var palette
    @AppStorage(AppStorageKeys.villageMapNames) private var showNames = false
    @AppStorage("village.map.navigationLocked.v3") private var navigationLocked = false
    @AppStorage(VillageCamera.Focus.storageKey) private var focus = VillageCamera.Focus.center
    @Binding var zoom: Double
    let bots: [VillageLifeBot]
    let night: Bool
    let cinematic: Bool
    let reduceMotion: Bool
    let offline: Bool
    var banner: String? = nil
    var paused = false
    var onSelect: (VillageLifeBot) -> Void
    let onSelectBuilding: (VillageZoneID) -> Void
    let onSelectProject: (VillageZoneID) -> Void
    let onSelectCemetery: () -> Void
    let onSelectCreator: () -> Void
    var demo = false
    var chronicle = VillageChronicle()
    var onBless: (String) -> Void = { _ in }

    @GestureState private var magnification: CGFloat = 1
    @GestureState private var translation: CGSize = .zero
    @ObservedObject private var ambience = VillageAmbienceHub.shared
    @State private var ambienceOpen = false
    private var mapSettings: VillageAmbience.Settings { demo ? .init() : ambience.settings("village") }
    @State private var followingID: String?
    @State private var onscreen = false
    @State private var budget = VillageRenderBudget.current
    @State private var lastFrame: CGSize?
    @State private var arrival: Date?
    @State private var lastWelcome: Date?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var conservingPower = VillageResidentLook.conservingPower
    private var canAnimate: Bool {
        onscreen && scenePhase == .active && !paused && !reduceMotion && !systemReduceMotion
    }
    private var welcomesEnabled: Bool {
        canAnimate && !conservingPower && !bots.isEmpty
    }

    private func refreshBudget() {
        budget = .current
        conservingPower = VillageResidentLook.conservingPower
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var walks: [String: VillageStageGeometry.Walk] = [:]
    var walkSeconds: TimeInterval = 4

    private struct Walking: Equatable {
        let id: String
        let route: String
        let progress: Double
    }

    private struct MotionInput: Equatable {
        let walking: [Walking]
        let active: Bool
        let reduce: Bool
        let duration: TimeInterval
    }

    private var motionInput: MotionInput {
        let walking = bots.compactMap { bot -> Walking? in
            guard let target = bot.destinationZoneID, bot.pose == .walk else { return nil }
            return Walking(id: bot.id, route: bot.zoneID.rawValue + ":" + target.rawValue,
                           progress: bot.pathProgress)
        }
        return MotionInput(walking: walking, active: onscreen && scenePhase == .active && !paused,
                           reduce: reduceMotion || systemReduceMotion, duration: walkSeconds)
    }

    private func syncWalks(_ input: MotionInput) {
        let now = Date()
        var next: [String: VillageStageGeometry.Walk] = [:]
        for walker in input.walking where !input.reduce {
            next[walker.id] = VillageStageGeometry.Walk(
                previous: walks[walker.id], route: walker.route, progress: walker.progress,
                date: now, duration: input.duration, active: input.active
            )
        }
        walks = next
    }

    var body: some View {
        let input = motionInput
        ZStack {
            GeometryReader { geometry in
                TimelineView(.animation(minimumInterval: 1.0 / budget.mapFPS,
                                        paused: !input.active || input.reduce || (input.walking.isEmpty && arrival == nil))) { tick in
                    mapFrame(size: geometry.size, at: tick.date)
                }
            }
            .ignoresSafeArea(.container)
            mapStatus
            VStack {
                Spacer()
                mapControls
            }
        }
        .onChange(of: input, initial: true) { _, value in syncWalks(value) }
        .task(id: welcomesEnabled) {
            guard welcomesEnabled else { arrival = nil; return }
            let now = Date()
            guard now.timeIntervalSince(lastWelcome ?? .distantPast) > 60 else { return }
            lastWelcome = now
            arrival = now
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { arrival = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Landsbykort")
        .onAppear { onscreen = true; refreshBudget() }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in refreshBudget() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in refreshBudget() }
        .onDisappear {
            stopFollowing()
            onscreen = false
            arrival = nil
            walks.removeAll()
        }
        .modifier(VillageAmbienceLifecycle(scene: "village", enabled: !demo))
        .sheet(isPresented: $ambienceOpen) { VillageAmbienceView(scene: "village", title: "landsbyen") }
    }

    private func mapFrame(size: CGSize, at date: Date) -> some View {
        let scale = CGFloat(VillageCamera.clampZoom(zoom * Double(magnification)))
        let world = VillageCamera.worldSize(for: size)
        let placements = botPlacements(size: world, at: date)
        let followed = placements.first { $0.id == followingID }
        let pan = cameraOffset(followed: followed, scale: scale, size: size)
        return ZStack {
            mapContent(size: world, placements: placements, at: date)
                .scaleEffect(scale)
                .offset(pan)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if !navigationLocked { resetCamera() }
        })
        .gesture(
            MagnifyGesture()
                .updating($magnification) { value, current, _ in
                    if !navigationLocked { current = value.magnification }
                }
                .onEnded { value in
                    guard !navigationLocked else { return }
                    let finalScale = VillageCamera.clampZoom(zoom * Double(value.magnification))
                    zoom = finalScale > 1.001 ? finalScale : 1
                },
            including: navigationLocked ? .subviews : .all
        )
        .simultaneousGesture(
            DragGesture()
                .updating($translation) { value, current, _ in
                    if !navigationLocked { current = value.translation }
                }
                .onEnded { value in
                    guard !navigationLocked else { return }
                    let moved = cameraOffset(followed: followed, scale: scale, size: size,
                                             drag: value.translation)
                    followingID = nil
                    focus = VillageCamera.Focus(offset: moved, zoom: scale, frame: size)
                },
            including: navigationLocked ? .subviews : .all
        )
        .onChange(of: size, initial: true) { _, frame in
            if frame.width > 0, frame.height > 0 { lastFrame = frame }
        }
        .onChange(of: bots.map(\.id)) { _, ids in
            if let followingID, !ids.contains(followingID) { self.followingID = nil }
        }
    }

    private func stopFollowing() {
        guard let id = followingID else { return }
        if let frame = lastFrame, let target = botPlacements(size: VillageCamera.worldSize(for: frame), at: .now)
            .first(where: { $0.id == id }) {
            focus = VillageMapLayout.following(target.foot, zoom: CGFloat(VillageCamera.clampZoom(zoom)), frame: frame)
        }
        followingID = nil
    }

    private func resetCamera() {
        withAnimation(reduceMotion || paused ? nil : .easeOut(duration: 0.22)) {
            followingID = nil
            focus = .center
            zoom = 1
        }
    }

    private var mapControls: some View {
        HStack(spacing: 8) {
            placesMenu
            if let id = followingID, let bot = bots.first(where: { $0.id == id }) {
                Button(action: stopFollowing) {
                    Label(bot.displayName, systemImage: "xmark.circle.fill")
                        .font(.caption.bold()).lineLimit(1)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .fadedGlassSurface(tint: palette.card)
                }
                .accessibilityLabel("Stop med at følge " + bot.displayName)
            }
            Spacer(minLength: 0)
            if zoom > 1.001 || focus != .center || followingID != nil {
                Button(action: resetCamera) {
                    Image(systemName: "scope").frame(width: 44, height: 44)
                        .fadedGlassSurface(tint: palette.card)
                }.accessibilityLabel(VillageCopy.cameraReset)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text)
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var villageHUD: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Label(paused ? "På pause" : night ? "Aften" : "Dag", systemImage: paused ? "pause.fill" : night ? "moon.stars.fill" : "sun.max.fill")
                if let season = chronicle.season { Label(season.rawValue, systemImage: season.symbol) }
                if !bots.isEmpty { Label("\(bots.count) beboere", systemImage: "person.2.fill") }
            }
            Label(paused ? "På pause" : night ? "Aften" : "Dag", systemImage: paused ? "pause.fill" : night ? "moon.stars.fill" : "sun.max.fill")
        }
        .font(.caption.weight(.semibold)).foregroundStyle(palette.text)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .fadedGlassSurface(tint: palette.card)
    }

    private var placesMenu: some View {
        Menu {
            Toggle("Lås kortet", isOn: $navigationLocked)
            Toggle("Vis navne", isOn: $showNames)
            Button(VillageCopy.cameraReset, systemImage: "scope", action: resetCamera)
            if !demo { Button("Lys, lyd og stemning", systemImage: "sun.haze") { ambienceOpen = true } }
            Section("Steder") {
                ForEach(VillageZoneID.allCases, id: \.self) { zone in
                    Button(zone.placeTitle) { onSelectBuilding(zone) }
                }
                if !demo { Button("Kirkegården", action: onSelectCemetery) }
                Button(demo ? "Skaberens gaver" : "Kontoret", action: onSelectCreator)
            }
            if !bots.isEmpty {
                Section("Beboere") {
                    ForEach(bots.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }) { bot in
                        Menu(VillageChronicle.name(bot, among: bots) + " · " + bot.zoneID.title) {
                            Button("Følg i landsbyen", systemImage: "scope") { follow(bot) }
                            Button("Åbn profil", systemImage: "person.crop.circle") { onSelect(bot) }
                            Button(bot.isVillageOnly ? "Brug en kraft" : "Giv en gave", systemImage: bot.isVillageOnly ? "sparkles" : "gift") { onBless(bot.id) }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: navigationLocked ? "lock.fill" : "map.fill")
                .font(.headline).frame(width: 44, height: 44)
                .foregroundStyle(palette.text).fadedGlassSurface(tint: palette.card)
        }
        .accessibilityLabel("Find et sted eller en beboer")
    }

    private func landmark(_ zone: VillageZoneID) -> (symbol: String, description: String)? {
        if chronicle.gatheringActive(zone) { return ("gift.fill", VillageChronicle.Gathering.title(zone)) }
        if chronicle.ballot(zone) != nil { return ("person.3.fill", "Beboerne stemmer om en udvidelse") }
        guard let custom = chronicle.invitation(at: zone) else { return nil }
        return (custom.activity == .community ? "person.2.fill" : "graduationcap.fill", custom.title)
    }

    private func mapContent(size: CGSize, placements: [BotPlacement], at date: Date) -> some View {
        let customMap = demo ? nil : ambience.image("village")
        return ZStack {
            if let map = customMap ?? VillageProductionArt.image(night ? "map-night" : "map-day") ?? VillageProductionArt.image("map-day") {
                Image(uiImage: map)
                    .resizable().interpolation(.none).scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped().brightness(mapSettings.brightness).saturation(mapSettings.saturation)
                    .overlay { VillageAmbienceLight(settings: mapSettings) }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            ForEach(VillageZoneID.allCases, id: \.self) { zone in
                Button { onSelectBuilding(zone) } label: {
                    Rectangle().fill(.clear).frame(width: max(52, size.width * 0.27), height: max(48, size.height * 0.079))
                        .contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            if let badge = landmark(zone) {
                                Image(systemName: badge.symbol)
                                    .font(.caption.bold()).foregroundStyle(palette.text)
                                    .frame(width: 26, height: 26).background(palette.card, in: Circle())
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(.plain)
                .position(buildingCenter(zone, size: size))
                .accessibilityLabel("Åbn \(zone.placeTitle)")
                .accessibilityValue(landmark(zone)?.description ?? "")
            }
            if customMap == nil {
                paintedPlaces(size: size)
                VillageCommonsArt(book: chronicle, night: night)
                projectTargets(size: size)
            } else {
                // A custom background may still rely on the original editor anchors.
                // There is no painted cemetery in the bundled artwork. Both menus
                // keep it available without opening it from the vegetable garden.
                mapMarker("Kirkegård", symbol: "leaf", center: VillageMapLayout.cemetery,
                          size: size, width: 80, height: 76, action: onSelectCemetery)
                mapMarker("Kontoret", symbol: "desktopcomputer", center: VillageMapLayout.creator,
                          size: size, width: max(48, size.width * 0.16), height: max(48, size.height * 0.063),
                          action: onSelectCreator)
            }
            ForEach(placements) { placement in
                let look = VillageResidentLook(placement.bot)
                let greeting = welcome(for: placement.bot, look: look, at: date)
                botNode(placement.bot, at: placement.foot, look: look,
                        facing: greeting > 0 ? 0 : facing(placement, among: placements))
                    .offset(y: -look.greetingLift * greeting)
                    .overlay(alignment: .topLeading) {
                        if greeting > 0 {
                            Image(systemName: "hand.wave.fill")
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(look.greetingColor)
                                .frame(width: 22, height: 22).background(.black.opacity(0.76), in: Circle())
                                .rotationEffect(.degrees(18 * sin(date.timeIntervalSinceReferenceDate * look.greetingSpeed
                                                                 + look.phase * 6)), anchor: .bottom)
                                .position(x: placement.foot.x + 19 * look.scale,
                                          y: placement.foot.y - 46 * look.scale - 5)
                                .opacity(min(1, Double(greeting) * 4))
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .environment(\.villageStrideFrame, placement.step)
                    .environment(\.villageResidentLook, look)
            }
            if customMap == nil {
                VillageMapForeground(night: night)
                    .clipped().brightness(mapSettings.brightness).saturation(mapSettings.saturation)
                    .overlay { VillageAmbienceLight(settings: mapSettings) }
            }
            if customMap == nil { VillageWindowLights(night: night) }
            VillageSceneAtmosphere(outdoors: true, night: night, rain: mapSettings.sound == .rain || chronicle.season == .autumn,
                                   enabled: canAnimate && !conservingPower)
        }
        .frame(width: size.width, height: size.height)
    }

    private var mapStatus: some View {
        VStack(spacing: 8) {
            if !cinematic || paused { villageHUD.frame(maxWidth: .infinity, alignment: .leading) }
            if !cinematic && offline && banner != VillageCopy.speech("offline_rest") {
                Text(VillageCopy.pcUnavailable)
                    .font(.caption2.weight(.semibold))
                    .padding(8)
                    .foregroundStyle(palette.text)
                    .fadedGlassSurface(tint: palette.card)
            }
            if let banner, !banner.isEmpty, !cinematic || banner != VillageCopy.speech("offline_rest") {
                Text(banner)
                    .font(.caption2.weight(.semibold))
                    .padding(8)
                    .foregroundStyle(palette.text)
                    .fadedGlassSurface(tint: palette.card)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 56)
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
    }

    // Both day and night use the same 864 x 1821 artwork. These controls belong
    // to the world, so they follow the same pan/zoom as the painted locations.
    @ViewBuilder private func paintedPlaces(size: CGSize) -> some View {
        let scale = VillageMapLayout.imageRect(in: size).width / VillageMapLayout.sourceSize.width
        mapMarker(demo ? "Gaver" : "Kontoret", symbol: demo ? "gift.fill" : "desktopcomputer",
                  center: VillageMapLayout.pixel(690, 526), size: size,
                  width: 260 * scale, height: 164 * scale, action: onSelectCreator)
        mapMarker("Haven", symbol: "leaf.fill", center: VillageMapLayout.pixel(750, 1472),
                  size: size, width: 204 * scale, height: 168 * scale) { onSelectProject(.sleep) }
        // Keep the beds distinct even on very narrow split-screen layouts.
        let bedHeight = max(44, 124 * scale)
        let greenhouseBottom = 1472 * scale + max(44, 168 * scale) / 2
        let beds = VillageMapLayout.point(VillageMapLayout.pixel(658, 1624), in: size)
        Button { onSelectProject(.sleep) } label: {
            Color.clear.frame(width: max(44, 282 * scale), height: bedHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: beds.x, y: max(beds.y, greenhouseBottom + bedHeight / 2 + 0.5))
        .accessibilityHidden(true)
    }

    private func mapMarker(_ title: String, symbol: String, center: CGPoint, size: CGSize,
                           width: CGFloat, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Image(systemName: symbol).foregroundStyle(palette.cyan)
                    Text(title).foregroundStyle(palette.text)
                }.fixedSize()
                Image(systemName: symbol).foregroundStyle(palette.cyan).font(.system(size: 15, weight: .semibold))
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(palette.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.cyan.opacity(0.6)) }
            .shadow(color: .black.opacity(0.32), radius: 3, y: 1)
            .frame(width: max(44, width), height: max(44, height), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(MusePress())
        .position(VillageMapLayout.point(center, in: size))
        .accessibilityLabel("Åbn " + title)
    }

    // Same image coordinates as VillageCommonsArt, under the residents so their
    // taps win. Custom map images do not contain these illustrations.
    @ViewBuilder private func projectTargets(size: CGSize) -> some View {
        if chronicle.complete(.research) {
            projectButton(.research, x: 0.084, y: 0.162, size: size)
        }
        if chronicle.complete(.video) {
            projectButton(.video, x: 0.884, y: 0.185, size: size)
        }
        if chronicle.complete(.cafe) || chronicle.feastActive {
            projectButton(.cafe, x: 0.084, y: 0.654, size: size)
        }
        let flowers = chronicle.steps(.sleep)
        if flowers > 0 {
            let span = CGFloat(flowers - 1) * 0.022
            projectButton(.sleep, x: 0.035 + span / 2, y: 0.393, size: size, span: span + 0.030)
        }
    }

    private func projectButton(_ zone: VillageZoneID, x: CGFloat, y: CGFloat,
                               size: CGSize, span: CGFloat = 0.075) -> some View {
        let width = VillageMapLayout.imageRect(in: size).width
        let height = max(44, width * 0.06)
        let origin = VillageMapLayout.point(CGPoint(x: x, y: y), in: size)
        let buildingBottom = buildingCenter(zone, size: size).y + max(48, size.height * 0.079) / 2
        let centerY = max(origin.y, buildingBottom + height / 2 + 0.5)
        return Button { onSelectProject(zone) } label: {
            Color.clear.frame(width: max(44, width * span), height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: origin.x, y: centerY)
        .accessibilityLabel("Åbn " + VillageChronicle.project(zone))
        .accessibilityHint("Viser projektet i " + zone.title)
    }

    private func buildingCenter(_ zone: VillageZoneID, size: CGSize) -> CGPoint {
        VillageMapLayout.point(VillageMapLayout.building(zone), in: size)
    }

    private struct BotPlacement: Identifiable {
        let bot: VillageLifeBot
        let foot: CGPoint
        let direction: Int?
        let step: Int?
        var id: String { bot.id }
    }

    // Stable positions for all 24 residents. Keep the original first ten slots.
    private static let standingSlots: [CGPoint] = [
        .init(x: -20, y: 0), .init(x: 20, y: 0),
        .init(x: -28, y: 10), .init(x: 28, y: 10),
        .init(x: 0, y: -10), .init(x: 0, y: 10),
        .init(x: -14, y: -10), .init(x: 14, y: 10),
        .init(x: -14, y: 10), .init(x: 14, y: -10),
        .init(x: -28, y: -10), .init(x: 28, y: -10),
        .init(x: -7, y: 0), .init(x: 7, y: 0),
        .init(x: -34, y: 0), .init(x: 34, y: 0),
        .init(x: -21, y: 21), .init(x: 21, y: 21),
        .init(x: -7, y: 21), .init(x: 7, y: 21),
        .init(x: -35, y: 21), .init(x: 35, y: 21),
        .init(x: -14, y: 32), .init(x: 14, y: 32)
    ]

    // In artwork coordinates, slide a displaced foot along the rim rather than
    // sending it through the fountain. Separate people on the same radial line.
    private func outsideFountain(_ foot: CGPoint, in art: CGRect, index: Int) -> CGPoint {
        guard art.width > 0, art.height > 0 else { return foot }
        let sx = art.width / 864, sy = art.height / 1821
        let cx = art.minX + 436 * sx, cy = art.minY + 560 * sy
        let rx = 84 * sx, ry = 44 * sy
        let dx = (foot.x - cx) / rx, dy = (foot.y - cy) / ry
        let distance = hypot(dx, dy)
        let margin = 1.015 + CGFloat(index) * 0.003
        guard distance < margin else { return foot }
        guard distance > 0 else { return CGPoint(x: cx, y: cy + ry * margin) }
        return CGPoint(x: cx + rx * dx * margin / distance,
                       y: cy + ry * dy * margin / distance)
    }

    private func botPlacements(size: CGSize, at date: Date) -> [BotPlacement] {
        let art = VillageMapLayout.imageRect(in: size)
        let spread = min(1, size.width / 330)
        return bots.sorted { $0.id < $1.id }.enumerated().map { index, bot in
            var display = bot
            let walking = bot.pose == .walk && bot.destinationZoneID != nil
            if !reduceMotion, let target = bot.destinationZoneID, let walk = walks[bot.id],
               walk.route == bot.zoneID.rawValue + ":" + target.rawValue {
                display.pathProgress = walk.progress(at: date)
            }
            let sample = VillageMapLayout.routeSample(for: display)
            let point = VillageMapLayout.point(sample.point, in: size)
            let slot = index < Self.standingSlots.count ? Self.standingSlots[index]
                : CGPoint(x: 0, y: 44 + CGFloat(index - Self.standingSlots.count) * 12)
            let edgeDistance = min(display.pathProgress, 1 - display.pathProgress)
            let width: CGFloat = walking ? max(0.08, 1 - CGFloat(edgeDistance) * 20) : 1
            let shifted = CGPoint(x: point.x + slot.x * spread * width, y: point.y + slot.y * width)
            let foot = outsideFountain(shifted, in: art, index: index)
            let step = walking && !reduceMotion
                ? VillageProductionArt.strideFrame(id: bot.id, progress: display.pathProgress, duration: walkSeconds)
                : nil
            return BotPlacement(bot: bot, foot: foot, direction: walking ? sample.direction : nil, step: step)
        }.sorted {
            $0.foot.y == $1.foot.y ? $0.id < $1.id : $0.foot.y < $1.foot.y
        }
    }

    private func follow(_ bot: VillageLifeBot) {
        navigationLocked = false
        withAnimation(reduceMotion || paused ? nil : .easeOut(duration: 0.25)) {
            followingID = bot.id
            zoom = max(zoom, 1.8)
        }
    }

    private func cameraOffset(followed: BotPlacement?, scale: CGFloat, size: CGSize, drag: CGSize? = nil) -> CGSize {
        let movement = drag ?? translation
        let current = followed.map { VillageMapLayout.following($0.foot, zoom: scale, frame: size) } ?? focus
        return current.offset(zoom: scale, frame: size, adding: movement)
    }

    /// Small, staggered greetings belong to the display only. Do not interrupt a task.
    private func welcome(for bot: VillageLifeBot, look: VillageResidentLook, at date: Date) -> CGFloat {
        guard let arrival, welcomesEnabled, bot.pose == .idle || bot.pose == .rest,
              !bot.pcJobRunning, !bot.pcJobQueued, bot.phoneTaskState != "running",
              bot.cafePartnerID == nil, bot.speechHint == nil, look.reaction == nil else { return 0 }
        let delay = look.trait == "quiet" ? 1.15 : (look.scale < 1 ? 0.05 : 0.38)
        let time = date.timeIntervalSince(arrival) - delay - look.phase * 0.8
        let span: Double = look.trait == "quiet" ? 0.95 : 1.55
        guard time > 0, time < span else { return 0 }
        return CGFloat(sin(time * .pi / span))
    }

    private func facing(_ placement: BotPlacement, among placements: [BotPlacement]) -> Int? {
        if let direction = placement.direction { return direction }
        guard placement.bot.pose == .talk, let partner = placements.first(where: {
            $0.id == placement.bot.cafePartnerID && $0.bot.zoneID == placement.bot.zoneID && $0.bot.destinationZoneID == nil
        }) else { return nil }
        return VillageStageGeometry.direction(from: placement.foot, to: partner.foot)
    }

    private func botNode(_ bot: VillageLifeBot, at foot: CGPoint, look: VillageResidentLook, facing: Int?) -> some View {
        let figureSize: CGFloat = (cinematic ? 50 : 52) * look.scale
        return Button {
            onSelect(bot)
        } label: {
            VillageBotSprite(bot: bot, size: figureSize,
                             animateWalk: canAnimate && (!conservingPower || bot.pose == .walk), facing: facing)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 3) {
                        if let gift = chronicle.residents[bot.id]?.activeGift {
                            Image(systemName: gift.symbol)
                                .font(.caption.bold()).foregroundStyle(.yellow)
                                .padding(4).background(.black.opacity(0.7), in: Circle())
                        } else if chronicle.residents[bot.id]?.stage == .elder {
                            Image(systemName: "laurel.leading").font(.caption.bold()).foregroundStyle(.yellow)
                        }
                        if bot.carrying != nil {
                            Image(systemName: "shippingbox.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        if bot.pcJobRunning {
                            Circle().fill(Color.green).frame(width: 8, height: 8).offset(x: -4, y: -2)
                        } else if bot.pcJobQueued {
                            Circle().fill(Color.yellow).frame(width: 8, height: 8).offset(x: -4, y: -2)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    if let speech = VillageCopy.speech(bot.speechHint) {
                        Text(speech)
                            .font(.caption2.weight(.semibold))
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                            .offset(y: -14)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .bottom) {
                    if showNames || followingID == bot.id {
                        VStack(spacing: 2) {
                            Text(bot.displayName).font(.caption2.bold()).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.65), in: Capsule())
                            if !cinematic {
                                Text(bot.poseLabel).font(.system(size: 8)).foregroundStyle(.white.opacity(0.85))
                                if let live = bot.pcLiveLabel, bot.pcJobRunning || bot.pcJobQueued {
                                    Text(live).font(.system(size: 7)).foregroundStyle(.mint)
                                }
                                needDots(bot.needs)
                            }
                        }
                        .frame(width: 86)
                        .alignmentGuide(.bottom) { $0[.top] }
                        .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        // Normalized artwork feet sit at y=114 of 128; keep their contact point on the path.
        .position(VillageStageGeometry.center(foot: foot, size: figureSize))
        .contextMenu {
            Button("Følg " + bot.displayName, systemImage: "scope") { follow(bot) }
            Button(bot.isVillageOnly ? "Brug en kraft" : "Giv en gave", systemImage: bot.isVillageOnly ? "sparkles" : "gift") { onBless(bot.id) }
            Button("Åbn profil", systemImage: "person.crop.circle") { onSelect(bot) }
        }
        .accessibilityLabel(accessibilityText(for: bot, look: look))
    }

    private func accessibilityText(for bot: VillageLifeBot, look: VillageResidentLook) -> String {
        var parts = ["\(VillageChronicle.name(bot, among: bots)), \(bot.poseLabel) på \(bot.zoneID.title)"]
        if !look.description.isEmpty { parts.append(look.description) }
        if let resident = chronicle.residents[bot.id] {
            if look.scale == 1 { parts.append(resident.age) }
            if let gift = resident.activeGift { parts.append("Gave " + gift.title) }
        }
        if bot.pcJobRunning { parts.append("PC-opgave i gang") }
        else if bot.pcJobQueued { parts.append("Venter på en opgave") }
        return parts.joined(separator: ", ")
    }

    private func needDots(_ needs: VillageNeeds) -> some View {
        HStack(spacing: 3) {
            Circle().fill(needs.energy < 0.35 ? .red : .green).frame(width: 4, height: 4)
            Circle().fill(needs.social < 0.35 ? .orange : .cyan).frame(width: 4, height: 4)
            Circle().fill(needs.fulfillment < 0.35 ? .yellow : .blue).frame(width: 4, height: 4)
        }
        .accessibilityHidden(true)
    }
}
