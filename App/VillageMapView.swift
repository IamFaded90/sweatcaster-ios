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
                stamp(["...##.....", "..#ww#....", ".#wwww#...", "#wwwwww#..", "#bbbbbb#..", ".#rsys#...", ".#rrys#...", ".#wwww#...", "...#b#....", "..##b##..."], x: 0.305, y: 0.282)
            }
            if book.complete(.video) {
                stamp(["#############", "#sssssssssss#", "#ssoosssssys#", "#sssssssssss#", "#sssggssggss#", "#sggllggllgg#", "#############", ".#b#.....#b#.", ".###.....###."], x: 0.881, y: 0.571)
            }
            if book.complete(.cafe) || book.feastActive {
                stamp(["..o...oyo...", ".#ywwwrrww#.", "#wwoywwywww#", "#rrrrrrrrrr#", ".#b#....#b#.", ".###....###."], x: 0.165, y: 0.545)
            }
            for i in 0..<book.steps(.sleep) {
                let xx = CGFloat(i) * 0.034 + 0.33
                let yy = 0.705 + CGFloat(i % 2) * 0.028
                stamp(["..y..", ".yoy.", "..g.l", ".lgg.", "..g.."], x: xx, y: yy)
            }
            if book.feastActive {
                stamp(["#...........#", ".##.......##.", ".rr###.###yy.", "..r.ss#rr.y..", ".....sy.r...."], x: 0.20, y: 0.338)
                stamp(["#...........#", ".##.......##.", ".yy###.###ss.", "..y.rr#yy.s..", ".....ry.y...."], x: 0.824, y: 0.33)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor struct VillageMapView: View {
    @Environment(\.fadedPalette) private var palette
    @AppStorage(AppStorageKeys.villageMapNames) private var showNames = true
    @AppStorage("village.map.navigationLocked.v2") private var navigationLocked = true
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
    var onSelectBuilding: (VillageZoneID) -> Void = { _ in }
    var onSelectCemetery: () -> Void = {}
    var onSelectCreator: () -> Void = {}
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

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let scale = CGFloat(VillageCamera.clampZoom(zoom * Double(magnification)))
            let placements = botPlacements(size: size)
            let followed = placements.first { $0.id == followingID }
            let pan = cameraOffset(followed: followed, scale: scale, size: size)
            ZStack {
                mapContent(size: size, placements: placements)
                    .scaleEffect(scale)
                    .offset(pan)
                    .animation(reduceMotion || paused ? nil : .linear(duration: 0.25), value: pan)
                mapStatus
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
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
                        guard !navigationLocked, scale > 1.001 else { return }
                        let moved = cameraOffset(followed: followed, scale: scale, size: size,
                                                 drag: value.translation)
                        followingID = nil
                        focus = VillageCamera.Focus(offset: moved, zoom: scale, frame: size)
                    },
                including: !navigationLocked && scale > 1.001 ? .all : .subviews
            )
            .onChange(of: zoom, initial: true) { _, value in
                if VillageCamera.clampZoom(value) <= 1.001, focus != .center { focus = .center }
            }
            .onChange(of: bots.map(\.id)) { _, ids in
                if let followingID, !ids.contains(followingID) { self.followingID = nil }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(LinearGradient(colors: [FadedBrand.mint.opacity(0.4), .white.opacity(0.08), FadedBrand.blue.opacity(0.28)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    Button { navigationLocked.toggle() } label: {
                        Image(systemName: navigationLocked ? "lock.fill" : "hand.draw")
                            .frame(width: 44, height: 44).fadedGlassSurface()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(navigationLocked ? "Kortet er låst" : "Flyt kortet")
                    .accessibilityHint("Zoomskyderen virker også, når kortet er låst")
                    placesMenu
                    if let followed {
                        Button {
                            focus = VillageCamera.Focus(offset: pan, zoom: scale, frame: size)
                            followingID = nil
                        } label: {
                            ViewThatFits(in: .horizontal) {
                                Label(followed.bot.displayName, systemImage: "xmark.circle.fill")
                                    .font(.caption).lineLimit(1).fixedSize()
                                    .padding(.horizontal, 10).frame(minHeight: 44)
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }
                            .fadedGlassSurface()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop med at følge " + followed.bot.displayName)
                    }
                    Spacer(minLength: 0)
                    if zoom > 1.001 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                zoom = 1
                                followingID = nil
                            }
                        } label: {
                            Label(VillageCopy.cameraReset, systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .fadedGlassSurface()
                        }
                        .accessibilityLabel(VillageCopy.cameraReset)
                    }
                }
                .padding(10)
            }
        }
        .frame(height: cinematic ? 520 : 420)
        .shadow(color: .black.opacity(0.38), radius: 16, y: 7)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Landsbykort")
        .onAppear { onscreen = true }
        .onDisappear { onscreen = false }
        .modifier(VillageAmbienceLifecycle(scene: "village", enabled: !demo))
        .sheet(isPresented: $ambienceOpen) { VillageAmbienceView(scene: "village", title: "landsbyen") }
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
            if !demo { Button("Lys, lyd og stemning", systemImage: "sun.haze") { ambienceOpen = true } }
            Section("Steder") {
                ForEach(VillageZoneID.allCases, id: \.self) { zone in
                    Button(zone.title) { onSelectBuilding(zone) }
                }
                if !demo { Button("Kirkegården", action: onSelectCemetery) }
                Button(demo ? "Skaberens gaver" : "Skaberens kontor", action: onSelectCreator)
            }
            if !bots.isEmpty {
                Section("Beboere") {
                    ForEach(bots.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }) { bot in
                        Menu(VillageChronicle.name(bot, among: bots) + " · " + bot.zoneID.title) {
                            Button("Følg i landsbyen", systemImage: "scope") { follow(bot) }
                            Button("Åbn profil", systemImage: "person.crop.circle") { onSelect(bot) }
                            Button("Giv en gave", systemImage: "gift") { onBless(bot.id) }
                        }
                    }
                }
            }
        } label: {
            Label("Find", systemImage: "map")
                .font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                .fadedGlassSurface()
        }
        .accessibilityLabel("Find et sted eller en beboer")
    }

    private func landmark(_ zone: VillageZoneID) -> (symbol: String, description: String)? {
        if chronicle.gatheringActive(zone) { return ("gift.fill", VillageChronicle.Gathering.title(zone)) }
        if chronicle.ballot(zone) != nil { return ("person.3.fill", "Beboerne stemmer om en udvidelse") }
        guard let custom = chronicle.invitation(at: zone) else { return nil }
        return (custom.activity == .community ? "person.2.fill" : "graduationcap.fill", custom.title)
    }

    private func mapContent(size: CGSize, placements: [BotPlacement]) -> some View {
        ZStack {
            if let map = (demo ? nil : ambience.image("village")) ?? VillageProductionArt.image(night ? "map-night" : "map-day") {
                Image(uiImage: map)
                    .resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
                    .brightness(mapSettings.brightness).saturation(mapSettings.saturation)
                    .overlay { VillageAmbienceLight(settings: mapSettings) }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            ForEach(VillageZoneID.allCases, id: \.self) { zone in
                Button { onSelectBuilding(zone) } label: {
                    Rectangle().fill(.clear).frame(width: 80, height: 76)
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
                .accessibilityLabel("Åbn \(zone.title)")
                .accessibilityValue(landmark(zone)?.description ?? "")
            }
            if !demo {
                Button(action: onSelectCemetery) {
                    Color.clear.frame(width: 80, height: 76).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(VillageMapLayout.point(VillageMapLayout.cemetery, in: size))
                .accessibilityLabel("Åbn Kirkegården")
            }
            Button(action: onSelectCreator) {
                VillageCreatorMonument()
            }
            .buttonStyle(.plain)
            .position(VillageMapLayout.point(VillageMapLayout.creator, in: size))
            .accessibilityLabel(demo ? "Åbn Skaberens gaver" : "Åbn Skaberens kontor")
            VillageCommonsArt(book: chronicle, night: night)
            ForEach(placements) { placement in
                botNode(placement.bot, at: placement.foot, facing: facing(placement, among: placements))
            }
            if demo || ambience.image("village") == nil {
                VillageMapForeground(night: night)
                    .brightness(mapSettings.brightness).saturation(mapSettings.saturation)
                    .overlay { VillageAmbienceLight(settings: mapSettings) }
            }
            VillageWindowLights(night: night)
            VillageSceneAtmosphere(outdoors: true, night: night, rain: mapSettings.sound == .rain || chronicle.season == .autumn,
                                   enabled: !paused && !reduceMotion)
        }
        .frame(width: size.width, height: size.height)
    }

    private var mapStatus: some View {
        VStack(spacing: 8) {
            villageHUD.frame(maxWidth: .infinity, alignment: .leading)
            if offline && banner != VillageCopy.speech("offline_rest") {
                Text(VillageCopy.pcUnavailable)
                    .font(.caption2.weight(.semibold))
                    .padding(8)
                    .foregroundStyle(palette.text)
                    .fadedGlassSurface(tint: palette.card)
            }
            if let banner, !banner.isEmpty {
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

    private struct BuildingSpot: Identifiable {
        let id: VillageZoneID
        var zone: VillageZoneID { id }
    }

    private var buildingsSorted: [BuildingSpot] {
        VillageZoneID.allCases
            .map(BuildingSpot.init)
            .sorted { $0.zone.pointIndex < $1.zone.pointIndex }
    }

    private func terrainLayer(size: CGSize) -> some View {
        let tile = VillageAssets.image(named: "terrain_grass", subdirectory: "tiles")
        return Canvas { context, canvas in
            context.fill(Path(CGRect(origin: .zero, size: canvas)),
                         with: .color(night ? Color(red: 0.05, green: 0.14, blue: 0.14) : Color(red: 0.10, green: 0.32, blue: 0.24)))
            guard let tile else { return }
            let stepX: CGFloat = 48
            let stepY: CGFloat = 24
            var row = 0
            var y: CGFloat = 40
            while y < canvas.height - 20 {
                var x: CGFloat = row % 2 == 0 ? 8 : 32
                while x < canvas.width {
                    context.draw(Image(uiImage: tile),
                                 in: CGRect(x: x, y: y, width: 64, height: 32))
                    x += stepX
                }
                y += stepY
                row += 1
            }
        }
        .allowsHitTesting(false)
    }

    private func pathLayer(size: CGSize) -> some View {
        let plaza = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let stone = VillageAssets.image(named: "terrain_plaza", subdirectory: "tiles")
        let cross = VillageAssets.image(named: "path_cross", subdirectory: "tiles")
        let paths = VillageZoneID.allCases.map { zone in
            let anchor = VillageLifeSimulator.mapPoint(zone: zone, size: size)
            return CGPoint(x: anchor.x, y: anchor.y + 36)
        }
        return Canvas { context, _ in
            if let stone {
                let tile = context.resolve(Image(uiImage: stone).interpolation(.none))
                for destination in paths {
                    let dx = destination.x - plaza.x
                    let dy = destination.y - plaza.y
                    let steps = max(1, Int(ceil(max(abs(dx) / 24, abs(dy) / 15))))
                    for step in 1...steps {
                        let fraction = CGFloat(step) / CGFloat(steps)
                        context.draw(tile, at: CGPoint(x: plaza.x + dx * fraction, y: plaza.y + dy * fraction))
                    }
                }
            }
            if let cross {
                context.draw(Image(uiImage: cross).interpolation(.none),
                             in: CGRect(x: plaza.x - 36, y: plaza.y - 18, width: 72, height: 36))
            }
        }
        .allowsHitTesting(false)
    }

    private func buildingStack(_ spot: BuildingSpot, size: CGSize) -> some View {
        let base = spot.zone.buildingAsset
        return ZStack {
            VillagePixelImage(name: base + "_shadow", folder: "buildings", width: 150, height: 150)
                .offset(x: 6, y: 8)
            VillagePixelImage(name: base, folder: "buildings", width: 150, height: 150)
            if night {
                VillagePixelImage(name: base + "_windows_night", folder: "buildings", width: 150, height: 150)
            }
            if !cinematic {
                Text(spot.zone.title)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.45), in: Capsule())
                    .offset(y: 62)
            }
        }
        .position(buildingCenter(spot.zone, size: size))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func buildingCenter(_ zone: VillageZoneID, size: CGSize) -> CGPoint {
        VillageMapLayout.point(VillageMapLayout.building(zone), in: size)
    }

    private func propLayer(size: CGSize) -> some View {
        ZStack {
            VillagePixelImage(name: "prop_tree", folder: "props", width: 40, height: 60)
                .position(x: size.width * 0.12, y: size.height * 0.32)
            VillagePixelImage(name: "prop_tree", folder: "props", width: 40, height: 60)
                .position(x: size.width * 0.88, y: size.height * 0.58)
            VillagePixelImage(name: "prop_lamp", folder: "props", width: 22, height: 44)
                .position(x: size.width * 0.42, y: size.height * 0.46)
            VillagePixelImage(name: "prop_lamp", folder: "props", width: 22, height: 44)
                .position(x: size.width * 0.58, y: size.height * 0.54)
            VillagePixelImage(name: "prop_sign", folder: "props", width: 28, height: 28)
                .position(x: size.width * 0.5, y: size.height * 0.62)
        }
        .allowsHitTesting(false)
    }

    private struct BotPlacement: Identifiable {
        let bot: VillageLifeBot
        let foot: CGPoint
        var id: String { bot.id }
    }

    private func botPlacements(size: CGSize) -> [BotPlacement] {
        // Each bot keeps the same offset in every zone and along each route.
        let slots = [
            CGPoint(x: -20, y: 0), CGPoint(x: 20, y: 0),
            CGPoint(x: -28, y: 10), CGPoint(x: 28, y: 10),
            CGPoint(x: 0, y: -10), CGPoint(x: 0, y: 10),
            CGPoint(x: -14, y: -10), CGPoint(x: 14, y: 10),
            CGPoint(x: -14, y: 10), CGPoint(x: 14, y: -10)
        ]
        let spread = min(1, size.width / 330)
        return bots.sorted { $0.id < $1.id }.enumerated().map { index, bot in
            let point = VillageMapLayout.foot(for: bot, in: size)
            let slot = slots[index % slots.count]
            return BotPlacement(bot: bot, foot: CGPoint(x: point.x + slot.x * spread, y: point.y + slot.y))
        }.sorted {
            $0.foot.y == $1.foot.y ? $0.id < $1.id : $0.foot.y < $1.foot.y
        }
    }

    private func follow(_ bot: VillageLifeBot) {
        followingID = bot.id
        navigationLocked = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { zoom = max(zoom, 1.8) }
    }

    private func cameraOffset(followed: BotPlacement?, scale: CGFloat, size: CGSize, drag: CGSize? = nil) -> CGSize {
        let movement = drag ?? translation
        guard let followed else { return focus.offset(zoom: scale, frame: size, adding: movement) }
        let offset = CGSize(width: (size.width / 2 - followed.foot.x) * scale + movement.width,
                            height: (size.height / 2 - followed.foot.y + 20) * scale + movement.height)
        return VillageCamera.clampOffset(offset, zoom: scale, frame: size,
                                         content: VillageMapLayout.imageRect(in: size).size)
    }

    private func facing(_ placement: BotPlacement, among placements: [BotPlacement]) -> Int? {
        guard placement.bot.pose == .talk, let partner = placements.first(where: {
            $0.id == placement.bot.cafePartnerID && $0.bot.zoneID == placement.bot.zoneID && $0.bot.destinationZoneID == nil
        }) else { return nil }
        return VillageStageGeometry.direction(from: placement.foot, to: partner.foot)
    }

    private func botNode(_ bot: VillageLifeBot, at foot: CGPoint, facing: Int?) -> some View {
        let figureSize: CGFloat = cinematic ? 58 : 52
        return Button {
            onSelect(bot)
        } label: {
            VillageBotSprite(bot: bot, size: figureSize, animateWalk: onscreen && !paused && !reduceMotion, facing: facing)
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
                    if showNames {
                        VStack(spacing: 2) {
                            Text(bot.displayName).font(.caption2.bold()).lineLimit(1)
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
            Button("Giv en gave", systemImage: "gift") { onBless(bot.id) }
            Button("Åbn profil", systemImage: "person.crop.circle") { onSelect(bot) }
        }
        .accessibilityLabel(accessibilityText(for: bot))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: bot.zoneID)
        .animation(reduceMotion ? nil : .linear(duration: 0.25), value: bot.pathProgress)
    }

    private func accessibilityText(for bot: VillageLifeBot) -> String {
        var parts = ["\(VillageChronicle.name(bot, among: bots)), \(bot.poseLabel) på \(bot.zoneID.title)"]
        if let resident = chronicle.residents[bot.id] {
            parts.append(resident.age)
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

private struct VillageChurchLandmark: View {
    let count: Int

    var body: some View {
        ZStack {
            Canvas { context, size in
                let sx = size.width / 112
                let sy = size.height / 92
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }
                var island = Path()
                island.move(to: point(5, 56)); island.addLine(to: point(54, 34))
                island.addLine(to: point(108, 56)); island.addLine(to: point(58, 82))
                island.closeSubpath()
                context.fill(island, with: .color(Color(red: 0.25, green: 0.43, blue: 0.40)))
                let church = CGRect(x: 54 * sx, y: 30 * sy, width: 29 * sx, height: 31 * sy)
                context.fill(Path(church), with: .color(Color(red: 0.70, green: 0.75, blue: 0.66)))
                var roof = Path()
                roof.move(to: point(49, 31)); roof.addLine(to: point(67, 17))
                roof.addLine(to: point(88, 31)); roof.closeSubpath()
                context.fill(roof, with: .color(Color(red: 0.22, green: 0.36, blue: 0.42)))
                context.fill(Path(CGRect(x: 65 * sx, y: 43 * sy, width: 8 * sx, height: 18 * sy)),
                             with: .color(Color(red: 0.72, green: 0.50, blue: 0.30)))
                for x in [CGFloat(27), CGFloat(43)] {
                    context.fill(Path(roundedRect: CGRect(x: x * sx, y: 47 * sy,
                                                          width: 10 * sx, height: 17 * sy), cornerRadius: 4 * sx),
                                 with: .color(Color(red: 0.67, green: 0.74, blue: 0.71)))
                }
            }
            VStack {
                Spacer()
                Text("Kirkegård · \(count)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: Capsule())
            }
        }
        .frame(width: 112, height: 92)
        .contentShape(Rectangle())
    }
}

private struct VillageCreatorMonument: View {
    var body: some View {
        VStack(spacing: 0) {
            if let image = VillageAssets.image(named: "creator", subdirectory: "new") {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 32, height: 32).clipShape(Circle())
                    .overlay(Circle().strokeBorder(FadedBrand.mint.opacity(0.7), lineWidth: 2))
            }
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(red: 0.38, green: 0.52, blue: 0.52))
                .frame(width: 38, height: 8)
            Text("SKABEREN").font(.system(size: 7, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 3).background(.black.opacity(0.65))
        }
        .frame(width: 52, height: 54)
        .contentShape(Rectangle())
    }
}
