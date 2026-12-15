import SwiftUI
import UIKit

/// Actual measured atlas rectangles, not an assumed grid copied from the trial manifest.
enum VillageProductionArt {
    struct Frame: Decodable {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }
    struct Atlas: Decodable {
        let rows: [[Frame]]
        let maxHeight: Int
    }
    private static let atlas: [String: Atlas] = {
        guard let url = url("characters", fileExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Atlas].self, from: data)) ?? [:]
    }()
    private static let sourceCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private static let frameCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    static func url(_ name: String, fileExtension ext: String = "png") -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Village/final")
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "final")
    }

    static func image(_ name: String) -> UIImage? {
        if let cached = sourceCache.object(forKey: name as NSString) { return cached }
        guard let url = url(name), let image = UIImage(contentsOfFile: url.path) else { return nil }
        let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        sourceCache.setObject(image, forKey: name as NSString, cost: cost)
        return image
    }

    private static func walkAtlasName(_ character: String) -> String {
        character == VillageCharacterCatalog.lumi.id ? "saga" : character
    }

    static func hasCharacter(_ name: String) -> Bool { atlas[walkAtlasName(name)] != nil }

    @MainActor static func still(character: String) -> UIImage? {
        VillageSynfigFrames.poster(character: character)
            ?? frame(character: character, direction: 0, step: 0)
    }

    static func step(at date: Date?) -> Int {
        guard let date else { return 0 }
        return Int(max(0, date.timeIntervalSinceReferenceDate) * 8) % 8
    }

    /// Keep a reproducible cadence for each resident, even when sprites share artwork.
    static func strideFrame(id: String, progress: Double, duration: TimeInterval) -> Int {
        let seed = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let offset = Int(seed & 7)
        let rate = 7.5 + Double((seed >> 3) % 11) / 10
        let elapsed = progress.isFinite ? max(0, min(1, progress)) : 0
        let seconds = duration.isFinite ? max(0, min(60, duration)) : 4
        return (offset + Int(elapsed * seconds * rate)) % 8
    }

    static func frame(character: String, direction: Int, step: Int) -> UIImage? {
        let atlasName = walkAtlasName(character)
        guard let sheet = atlas[atlasName], !sheet.rows.isEmpty, sheet.maxHeight > 0 else { return nil }
        let row = Int((Double((direction % 16 + 16) % 16) / 16 * Double(sheet.rows.count)).rounded()) % sheet.rows.count
        let frames = sheet.rows[row]
        guard !frames.isEmpty else { return nil }
        let column = min(frames.count - 1, max(0, step % 8) * frames.count / 8)
        let key = "\(character):\(row):\(column)" as NSString
        if let cached = frameCache.object(forKey: key) { return cached }
        let rect = frames[column]
        guard let source = image("walk-" + atlasName)?.cgImage,
              let crop = source.cropping(to: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)) else { return nil }
        let sprite = character == VillageCharacterCatalog.lumi.id ? lumiWalkOutfit(crop) ?? crop : crop
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let result = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            context.cgContext.interpolationQuality = .none
            let scale = 104.0 / CGFloat(sheet.maxHeight)
            let width = CGFloat(rect.width) * scale
            let height = CGFloat(rect.height) * scale
            UIImage(cgImage: sprite).draw(in: CGRect(x: (128 - width) / 2, y: 114 - height, width: width, height: height))
        }
        frameCache.setObject(result, forKey: key, cost: 128 * 128 * 4)
        return result
    }

    private static func lumiWalkOutfit(_ sprite: CGImage) -> CGImage? {
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: sprite.width, height: sprite.height,
                                     bitsPerComponent: 8, bytesPerRow: sprite.width * 4,
                                     space: colorSpace, bitmapInfo: bitmapInfo),
              let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        canvas.draw(sprite, in: CGRect(x: 0, y: 0, width: sprite.width, height: sprite.height))
        // Change Saga's olive fabric to lilac. Gold hair, skin, and transparent pixels stay intact.
        for offset in stride(from: 0, to: canvas.bytesPerRow * sprite.height, by: 4) {
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            let alpha = Int(pixels[offset + 3])
            guard (24..<145).contains(green), abs(red - green) <= 12, green - blue >= 12 else { continue }
            pixels[offset] = UInt8(min(alpha, green * 7 / 5 + alpha / 14))
            pixels[offset + 1] = UInt8(min(alpha, green * 9 / 10))
            pixels[offset + 2] = UInt8(min(alpha, green * 8 / 5 + alpha / 9))
        }
        return canvas.makeImage()
    }

    static func room(for character: String) -> String {
        switch character {
        case "eva", "nova", "theo": "room-media-studio"
        case "luna", "saga": "room-sleeping-corner"
        case "milo", "noah": "room-cafe"
        case "adam", "iris": "room-research-lab"
        default: "personal-office"
        }
    }

    static func portrait(_ name: String, expression: Int = 0) -> UIImage? {
        let index = min(3, max(0, expression))
        let key = "portrait:\(name):\(index)" as NSString
        if let cached = frameCache.object(forKey: key) { return cached }
        guard let source = image("expressions-" + name)?.cgImage else { return image("portrait-" + name) }
        let width = source.width / 2
        let height = source.height / 2
        guard let cropped = source.cropping(to: CGRect(x: (index % 2) * width, y: (index / 2) * height,
                                                      width: width, height: height)) else { return nil }
        let result = UIImage(cgImage: cropped)
        frameCache.setObject(result, forKey: key, cost: cropped.bytesPerRow * cropped.height)
        return result
    }
}

private struct VillageStrideFrameKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var villageStrideFrame: Int? {
        get { self[VillageStrideFrameKey.self] }
        set { self[VillageStrideFrameKey.self] = newValue }
    }
}

/// Display-only information. The simulator owns the event lifetime.
struct VillageResidentLook: Sendable {
    static var conservingPower: Bool {
        let device = ProcessInfo.processInfo
        return device.isLowPowerModeEnabled || device.thermalState == .serious || device.thermalState == .critical
    }

    let age: Int?
    let trait: String?
    let reaction: String?
    let phase: Double

    init(_ bot: VillageLifeBot? = nil) {
        age = bot?.residentAge
        trait = bot?.residentTrait
        let occupied = bot?.pcJobRunning == true || bot?.phoneTaskState == "running"
            || bot?.pose == .sleep || bot?.pose == .work
        reaction = occupied ? nil : bot?.residentReaction.flatMap { $0.isEmpty ? nil : $0 }
        let seed = (bot?.id ?? "").utf8.reduce(0) { ($0 * 31 + Int($1)) % 101 }
        phase = Double(seed) / 101
    }

    var scale: CGFloat {
        switch age ?? 18 {
        case 0...3: return 0.59
        case 4...7: return 0.69
        case 8...12: return 0.79
        case 13...17: return 0.9
        default: return 1
        }
    }

    var greetingLift: CGFloat {
        if trait == "quiet" { return 1.5 }
        if trait == "prankster" { return 6 }
        return scale < 1 ? 5 : 3
    }

    var greetingSpeed: Double {
        switch trait {
        case "quiet": return 7
        case "prankster": return 18
        case "curious": return 15
        default: return scale < 1 ? 14 : 11
        }
    }

    var greetingColor: Color {
        switch trait {
        case "creative": return Color(red: 1, green: 0.76, blue: 0.98)
        case "caring": return Color(red: 1, green: 0.70, blue: 0.65)
        case "prankster": return Color(red: 1, green: 0.87, blue: 0.36)
        case "curious": return .mint
        case "quiet": return Color(red: 0.72, green: 0.87, blue: 1)
        default: return .white
        }
    }

    var description: String {
        var words = [String]()
        if let age, (0...17).contains(age) { words.append("Barn, \(age) år") }
        switch trait {
        case "curious": words.append("Nysgerrig")
        case "caring": words.append("Omsorgsfuld")
        case "creative": words.append("Kreativ")
        case "prankster": words.append("Drillesyg")
        case "bully": words.append("Har tendens til at drille andre")
        case "quiet": words.append("Stille")
        default: break
        }
        if reaction != nil { words.append(reactionDescription) }
        return words.joined(separator: ", ")
    }

    var startled: Bool {
        guard let reaction else { return false }
        return reaction.contains("bolt") || reaction.contains("exclamationmark")
            || reaction.contains("frown") || reaction.contains("rain")
    }

    var affectionate: Bool { reaction?.contains("heart") == true }

    var reactionDescription: String {
        if startled { return "Reagerer på en konflikt" }
        if affectionate { return "Viser omsorg" }
        switch reaction {
        case "person.2.fill": return "Venskab"
        case "hands.clap.fill": return "Forsoning"
        case "birthday.cake.fill": return "Fødselsdag"
        case "figure.2.and.child.holdinghands": return "Familie"
        case "lightbulb.fill", "paintpalette.fill": return "En ny idé"
        case "magnifyingglass": return "Går på opdagelse"
        case "sun.max.fill": return "Opmuntring"
        case "theatermasks.fill": return "Drillerier"
        case "leaf.fill": return "Finder ro"
        case "house.fill": return "Hjemme"
        default: return "Social begivenhed"
        }
    }

    var reactionColor: Color {
        if startled { return Color(red: 1, green: 0.79, blue: 0.37) }
        if affectionate { return Color(red: 1, green: 0.60, blue: 0.71) }
        switch reaction {
        case "lightbulb.fill", "sun.max.fill", "sparkles", "birthday.cake.fill": return .yellow
        case "paintpalette.fill", "theatermasks.fill": return Color(red: 0.87, green: 0.76, blue: 1)
        default: return .mint
        }
    }
}

private struct VillageResidentLookKey: EnvironmentKey {
    static let defaultValue = VillageResidentLook()
}

extension EnvironmentValues {
    var villageResidentLook: VillageResidentLook {
        get { self[VillageResidentLookKey.self] }
        set { self[VillageResidentLookKey.self] = newValue }
    }
}

struct VillageCharacterMotion: View {
    @Environment(\.villageResidentLook) private var look
    @Environment(\.villageStrideFrame) private var strideFrame
    let character: String
    let pose: VillageActivity
    let direction: Int
    let date: Date?
    let mouth: Double

    var body: some View {
        let time = (date?.timeIntervalSinceReferenceDate ?? 0) + look.phase * 4.2
        let moving = date != nil
        let reacting = moving && look.reaction != nil && pose != .walk
        let pulse = reacting ? pow(max(0, sin(time * (look.startled ? 3.6 : 2.45))), 3) : 0
        let tilt = (look.phase > 0.5 ? 1.0 : -1.0) * pulse * (look.startled ? 5 : 2)
        let lift = CGFloat(pulse) * (look.startled ? 0.016 : 0.032)
        let breathing = moving ? sin(time * (pose == .sleep ? 1.8 : 2.8)) : 0
        let tapping = moving && pose == .work ? sin(time * 13) : 0
        let sipping = moving && pose == .rest ? pow(max(0, sin(time * 1.2)), 8) : 0
        let nod = pose == .talk && moving ? mouth : 0
        let step = pose == .walk ? (strideFrame ?? VillageProductionArt.step(at: date)) : 0
        GeometryReader { geometry in
            ZStack {
                if pose == .sleep { bed(size: geometry.size) }
                if let image = VillageProductionArt.frame(character: character, direction: direction, step: step) {
                    if pose != .walk && pose != .sleep {
                        VillagePresenceFigure(image: image,
                            state: pose == .talk ? .speaking : pose == .work ? .thinking : pose == .rest ? .resting : .idle,
                            animate: moving, mouth: mouth,
                            character: (direction % 16 + 16) % 16 == 0 ? character : nil)
                            .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.5, y: 114.0 / 128))
                            .offset(y: -lift * geometry.size.height)
                    } else {
                        Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .scaleEffect(x: pose == .sleep ? 0.72 : 1,
                                     y: bodyHeight(breathing: breathing, sipping: sipping),
                                     anchor: pose == .sleep ? .center : UnitPoint(x: 0.5, y: 114.0 / 128))
                        .rotationEffect(.degrees(pose == .sleep ? -90 : tapping * 1.3 + nod * 3))
                        .offset(y: pose == .sleep ? geometry.size.height * 0.12 : 0)
                    }
                }
                activityDetail(size: geometry.size, tapping: tapping, sipping: sipping, breathing: breathing)
                if let reaction = look.reaction {
                    socialMark(reaction, size: geometry.size, pulse: pulse)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func socialMark(_ symbol: String, size: CGSize, pulse: Double) -> some View {
        let side = min(28, max(15, size.width * 0.34))
        return Image(systemName: symbol)
            .font(.system(size: side * 0.57, weight: .bold))
            .foregroundStyle(look.reactionColor)
            .frame(width: side, height: side)
            .background(Color(red: 0.08, green: 0.10, blue: 0.17).opacity(0.92), in: Circle())
            .overlay { Circle().stroke(look.reactionColor.opacity(0.55), lineWidth: 1) }
            .scaleEffect(1 + CGFloat(pulse) * (look.affectionate ? 0.16 : 0.07))
            .offset(x: -size.width * 0.34, y: -size.height * 0.31 - CGFloat(pulse) * 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func bed(size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color(red: 0.17, green: 0.30, blue: 0.33))
            .frame(width: size.width * 0.86, height: size.height * 0.34)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.7)).frame(width: size.width * 0.18) }
            .offset(y: size.height * 0.15)
    }

    private func bodyHeight(breathing: Double, sipping: Double) -> CGFloat {
        switch pose {
        case .walk: return 1
        case .sleep: return 0.72 + CGFloat(breathing) * 0.018
        case .rest: return 0.9 + CGFloat(breathing) * 0.012 - CGFloat(sipping) * 0.025
        default: return 1 + CGFloat(breathing) * 0.014
        }
    }

    @ViewBuilder private func activityDetail(size: CGSize, tapping: Double, sipping: Double, breathing: Double) -> some View {
        if pose == .work {
            Image(systemName: "laptopcomputer")
                .font(.system(size: size.width * 0.29, weight: .bold))
                .foregroundStyle(.cyan).shadow(color: .black, radius: 1, y: 1)
                .offset(y: size.height * (0.12 + CGFloat(tapping) * 0.02))
        } else if (pose == .talk && look.reaction == nil) || mouth > 0.2 {
            Image(systemName: mouth > 0.2 ? "waveform" : "bubble.left.fill")
                .font(.system(size: size.width * 0.18)).foregroundStyle(FadedBrand.mint)
                .scaleEffect(1 + CGFloat(mouth) * 0.25)
                .offset(x: size.width * 0.27, y: -size.height * 0.28)
        } else if pose == .sleep {
            Text("z").font(.system(size: size.width * 0.19, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                .opacity(0.8 + breathing * 0.2)
                .offset(x: size.width * 0.24, y: size.height * (-0.16 - CGFloat(breathing) * 0.05))
        } else if pose == .rest {
            Image(systemName: "cup.and.saucer.fill").foregroundStyle(.orange)
                .font(.system(size: size.width * 0.16))
                .rotationEffect(.degrees(-sipping * 25))
                .offset(x: size.width * (0.2 - CGFloat(sipping) * 0.13),
                        y: size.height * (0.2 - CGFloat(sipping) * 0.43))
        }
    }
}

@MainActor struct VillageInteriorArtwork: View {
    let name: String
    let label: String
    var residents: [VillageLifeBot] = []
    var animateResidents = false
    var speakingID: String?
    var onHear: ((VillageLifeBot, Float) -> Void)?
    var onMoveSpeaker: ((String, Float) -> Void)?
    var ambienceScene: String? = nil
    var showNames = false
    var figureOverrides: [String: String] = [:]
    @ObservedObject private var ambience = VillageAmbienceHub.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var conservingPower = VillageResidentLook.conservingPower
    @State private var selectedPage = 0
    private let pageSize = 10
    private var pageCount: Int { max(1, (residents.count + pageSize - 1) / pageSize) }
    private var page: Int { min(selectedPage, pageCount - 1) }
    private var visibleResidents: [VillageLifeBot] {
        Array(residents.dropFirst(page * pageSize).prefix(pageSize))
    }

    private var canAnimate: Bool {
        animateResidents && scenePhase == .active && !reduceMotion && !calmMotion && !conservingPower
    }

    var body: some View {
        Group {
            if let image = ambienceScene.flatMap({ ambience.image($0) }) ?? VillageProductionArt.image(name) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .brightness(ambienceScene.map { ambience.settings($0).brightness } ?? 0)
                    .saturation(ambienceScene.map { ambience.settings($0).saturation } ?? 1)
                    .overlay { if let ambienceScene { VillageAmbienceLight(settings: ambience.settings(ambienceScene)) } }
                    .overlay { VillageSceneAtmosphere(enabled: canAnimate) }
                    .overlay { roomFigures }
            } else {
                Image(systemName: "house")
                    .font(.largeTitle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay { roomFigures }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if let ambienceScene { RoomWorksOverlay(scene: ambienceScene) } }
        .overlay(alignment: .topTrailing) {
            if pageCount > 1 { roomPager }
        }
        .onChange(of: pageCount) { _, _ in selectedPage = page }
        .onChange(of: name) { _, _ in selectedPage = 0 }
        .onChange(of: speakingID) { _, speaker in
            if let speaker, let index = residents.firstIndex(where: { $0.id == speaker }) {
                selectedPage = index / pageSize
            }
        }
        .fadedGlassSurface(radius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(onHear == nil ? roomDescription : "")
        .onAppear { conservingPower = VillageResidentLook.conservingPower }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            conservingPower = VillageResidentLook.conservingPower
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            conservingPower = VillageResidentLook.conservingPower
        }
    }

    private var roomPager: some View {
        Button {
            selectedPage = (page + 1) % pageCount
        } label: {
            HStack(spacing: 5) {
                Text("\(page + 1)/\(pageCount)").monospacedDigit()
                Image(systemName: "chevron.right")
            }
            .font(.caption.bold()).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.76), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 8)
        .accessibilityLabel("Vis næste gruppe beboere")
        .accessibilityValue("Side \(page + 1) af \(pageCount)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selectedPage = (page + 1) % pageCount
            case .decrement: selectedPage = (page + pageCount - 1) % pageCount
            @unknown default: break
            }
        }
    }

    private var roomDescription: String {
        visibleResidents.map { bot in
            [VillageChronicle.name(bot, among: residents), VillageResidentLook(bot).description]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }.joined(separator: ". ")
    }

    @ViewBuilder private var roomFigures: some View {
        if !residents.isEmpty {
            GeometryReader { canvas in
                let visible = visibleResidents
                ZStack {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, bot in
                        let place = VillageRoomPlacement(index: index, count: visible.count, in: canvas.size)
                        let look = VillageResidentLook(bot)
                        let figureSize = place.size * look.scale
                        VillageBotSprite(bot: bot, size: figureSize, animateWalk: canAnimate,
                                         facing: roomFacing(bot, index: index, among: visible, size: canvas.size),
                                         character: figureOverrides[bot.id])
                            .environment(\.villageResidentLook, look)
                            .offset(y: (place.size - figureSize) * (114.0 / 128 - 0.5))
                            .frame(width: place.size, height: place.size)
                            .shadow(color: .black.opacity(0.8), radius: 3, x: 1, y: 3)
                            .accessibilityHidden(true)
                            .overlay(alignment: .bottomTrailing) {
                                if let onHear {
                                    let active = speakingID == bot.id
                                    Button { onHear(bot, place.pan) } label: {
                                        Image(systemName: active ? "stop.fill" : "speaker.wave.2.fill")
                                            .font(.footnote.bold()).foregroundStyle(.white)
                                            .padding(7).background(.black.opacity(0.80), in: Circle())
                                            .frame(minWidth: 44, minHeight: 44)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel((active ? "Stop oplæsning af " : "Hør ") + VillageChronicle.name(bot, among: residents))
                                    .accessibilityValue(look.description)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if showNames {
                                    Text(bot.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                                        .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(.black.opacity(0.65), in: Capsule())
                                        .offset(y: 10)
                                        .allowsHitTesting(false)
                                }
                            }
                            .position(place.center)
                            .zIndex(place.inBack ? 0 : 1)
                            .onChange(of: place.pan) { _, pan in onMoveSpeaker?(bot.id, pan) }
                    }
                }
            }
            .allowsHitTesting(onHear != nil)
            .accessibilityHidden(onHear == nil)
        }
    }

    private func roomFacing(_ bot: VillageLifeBot, index: Int, among people: [VillageLifeBot], size: CGSize) -> Int? {
        guard bot.pose == .talk, let partner = people.firstIndex(where: { $0.id == bot.cafePartnerID }) else { return nil }
        return VillageStageGeometry.direction(from: VillageRoomPlacement(index: index, count: people.count, in: size).center,
                                               to: VillageRoomPlacement(index: partner, count: people.count, in: size).center)
    }

}

struct VillageRoomPlacement {
    let size: CGFloat
    let center: CGPoint
    let inBack: Bool
    let pan: Float

    init(index: Int, count: Int, in canvas: CGSize) {
        let frontCount = count <= 2 ? count : (count + 1) / 2
        inBack = index >= frontCount
        let columns = max(1, inBack ? count - frontCount : frontCount)
        let column = inBack ? index - frontCount : index
        let columnWidth = canvas.width * 0.94 / CGFloat(columns)
        let rowHeight = canvas.height * (inBack ? 0.51 : count <= 2 ? 0.85 : 0.69)
        size = min(208, columnWidth * (inBack ? 0.85 : 1), rowHeight)
        let feetY = canvas.height * (inBack ? 0.54 : 0.90)
        let stagger: CGFloat = inBack && columns == frontCount ? 0.25 : 0
        let x = canvas.width * 0.03 + (CGFloat(column) + 0.5 + stagger) * columnWidth
        center = CGPoint(x: min(x, canvas.width - size / 2),
                         y: feetY - size * (114.0 / 128.0 - 0.5))
        pan = canvas.width > 0 ? Float(max(-1, min(1, 2 * center.x / canvas.width - 1))) : 0
    }
}
