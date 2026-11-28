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
        let result = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { _ in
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

struct VillageCharacterMotion: View {
    let character: String
    let pose: VillageActivity
    let direction: Int
    let date: Date?
    let mouth: Double

    var body: some View {
        let time = date?.timeIntervalSinceReferenceDate ?? 0
        let moving = date != nil
        let breathing = moving ? sin(time * (pose == .sleep ? 1.8 : 2.8)) : 0
        let tapping = moving && pose == .work ? sin(time * 13) : 0
        let sipping = moving && pose == .rest ? pow(max(0, sin(time * 1.2)), 8) : 0
        let nod = pose == .talk && moving ? mouth : 0
        let step = pose == .walk ? VillageProductionArt.step(at: date) : 0
        GeometryReader { geometry in
            ZStack {
                if pose == .sleep { bed(size: geometry.size) }
                if let image = VillageProductionArt.frame(character: character, direction: direction, step: step) {
                    if pose != .walk && pose != .sleep {
                        VillagePresenceFigure(image: image,
                            state: pose == .talk ? .speaking : pose == .work ? .thinking : pose == .rest ? .resting : .idle,
                            animate: moving, mouth: mouth,
                            character: (direction % 16 + 16) % 16 == 0 ? character : nil)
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
            }
        }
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
        } else if pose == .talk || mouth > 0.2 {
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

    var body: some View {
        Group {
            if let image = ambienceScene.flatMap({ ambience.image($0) }) ?? VillageProductionArt.image(name) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .brightness(ambienceScene.map { ambience.settings($0).brightness } ?? 0)
                    .saturation(ambienceScene.map { ambience.settings($0).saturation } ?? 1)
                    .overlay { if let ambienceScene { VillageAmbienceLight(settings: ambience.settings(ambienceScene)) } }
                    .overlay { VillageSceneAtmosphere(enabled: animateResidents) }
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
        .fadedGlassSurface(radius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var roomFigures: some View {
        if !residents.isEmpty {
            GeometryReader { canvas in
                let visible = Array(residents.prefix(10))
                ZStack {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, bot in
                        let place = VillageRoomPlacement(index: index, count: visible.count, in: canvas.size)
                        VillageBotSprite(bot: bot, size: place.size, animateWalk: animateResidents,
                                         facing: roomFacing(bot, index: index, among: visible, size: canvas.size),
                                         character: figureOverrides[bot.id])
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
                                    .accessibilityLabel(active ? "Stop oplæsning" : "Hør " + bot.displayName)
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
