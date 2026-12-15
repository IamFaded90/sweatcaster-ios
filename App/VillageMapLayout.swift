import SwiftUI

/// Artwork, hit testing, camera and character feet share a single fitted rectangle.
enum VillageMapLayout {
    static let sourceSize = CGSize(width: 864, height: 1821)
    static let aspect = sourceSize.width / sourceSize.height
    private static let plan: VillageStageMap? = {
        guard let map = VillageStageMap.bundled, abs(map.aspect - aspect) < 0.000001 else { return nil }
        return map
    }()

    static func pixel(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x / sourceSize.width, y: y / sourceSize.height)
    }

    static let plaza = plan?.anchors["plaza"] ?? pixel(435, 688)
    static let cemetery = plan?.anchors["cemetery"] ?? pixel(582, 1490)
    static let creator = plan?.anchors["creator"] ?? pixel(436, 543)

    static func building(_ zone: VillageZoneID) -> CGPoint {
        if let point = plan?.anchors["building." + zone.rawValue] { return point }
        return switch zone {
        case .research: pixel(219, 193)
        case .video: pixel(670, 194)
        case .cafe: pixel(185, 1034)
        case .sleep: pixel(153, 555)
        }
    }

    static func entrance(_ zone: VillageZoneID) -> CGPoint {
        if let point = plan?.anchors[zone.rawValue] { return point }
        return switch zone {
        case .research: pixel(244, 323)
        case .video: pixel(673, 333)
        case .cafe: pixel(195, 1170)
        case .sleep: pixel(216, 702)
        }
    }

    // Preserve the paths around the courtyard furniture if the Tiled file cannot load.
    private static let fallbackPaths: [VillageZoneID: [CGPoint]] = [
        .research: [
            entrance(.research),
            pixel(248, 356), pixel(260, 386), pixel(278, 416), pixel(299, 446),
            pixel(319, 481), pixel(327, 499), pixel(332, 516), pixel(335, 532),
            pixel(337, 550), pixel(340, 570), pixel(344, 588), pixel(352, 606),
            pixel(363, 623), pixel(374, 637), pixel(387, 650), pixel(401, 663),
            pixel(417, 675),
            plaza
        ],
        .video: [
            entrance(.video),
            pixel(662, 358), pixel(645, 380), pixel(624, 399), pixel(602, 420),
            pixel(580, 444), pixel(562, 473), pixel(551, 495), pixel(542, 516),
            pixel(535, 536), pixel(530, 555), pixel(525, 576), pixel(518, 595),
            pixel(509, 613), pixel(496, 632), pixel(483, 647), pixel(469, 662),
            pixel(452, 675),
            plaza
        ],
        .cafe: [
            entrance(.cafe),
            pixel(204, 1186), pixel(221, 1199), pixel(243, 1208), pixel(270, 1214),
            pixel(301, 1216), pixel(332, 1214), pixel(362, 1209), pixel(390, 1200),
            pixel(416, 1188), pixel(439, 1172), pixel(458, 1153), pixel(472, 1131),
            pixel(479, 1109), pixel(479, 1085), pixel(472, 1061), pixel(459, 1037),
            pixel(443, 1015), pixel(427, 993), pixel(415, 969), pixel(410, 941),
            pixel(413, 911), pixel(421, 883), pixel(432, 856), pixel(443, 829),
            pixel(453, 800), pixel(458, 775), pixel(458, 753), pixel(455, 731),
            pixel(447, 710),
            plaza
        ],
        .sleep: [
            entrance(.sleep),
            pixel(237, 706), pixel(257, 712), pixel(279, 719), pixel(304, 724),
            pixel(333, 725), pixel(356, 722), pixel(378, 717), pixel(398, 710),
            pixel(417, 700),
            plaza
        ],
    ]

    static func imageRect(in size: CGSize) -> CGRect {
        let width = min(size.width, size.height * aspect)
        let height = width / aspect
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    static func point(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        let rect = imageRect(in: size)
        return CGPoint(x: rect.minX + normalized.x * rect.width, y: rect.minY + normalized.y * rect.height)
    }

    /// Freeze the exact visible camera when leaving follow mode for a room.
    static func following(_ foot: CGPoint, zoom: CGFloat, frame: CGSize) -> VillageCamera.Focus {
        let world = VillageCamera.worldSize(for: frame)
        return VillageCamera.Focus(offset: CGSize(width: (world.width / 2 - foot.x) * zoom,
                                                  height: (world.height / 2 - foot.y + 20) * zoom),
                                   zoom: zoom, frame: frame)
    }

    static func foot(for bot: VillageLifeBot, in size: CGSize) -> CGPoint {
        point(routeSample(for: bot).point, in: size)
    }

    static func route(from: VillageZoneID, to: VillageZoneID) -> [CGPoint] {
        if from == to { return [entrance(from)] }
        if let path = plan?.route(from: from.rawValue, to: to.rawValue) { return path }
        let start = fallbackPaths[from] ?? [entrance(from), plaza]
        let end = fallbackPaths[to] ?? [entrance(to), plaza]
        return start + Array(end.reversed().dropFirst())
    }

    static func routeSample(for bot: VillageLifeBot) -> VillageStageGeometry.Sample {
        guard let destination = bot.destinationZoneID, destination != bot.zoneID else {
            return .init(point: entrance(bot.zoneID), direction: 0)
        }
        return VillageStageGeometry.sample(route: route(from: bot.zoneID, to: destination),
                                           progress: bot.pathProgress, aspect: Double(aspect))
    }
}

/// Redraw just the roof silhouettes, never the doors or the tiled walking lanes.
struct VillageMapForeground: View {
    let night: Bool
    private static let roofs: [[(CGFloat, CGFloat)]] = [
        [
            (35, 80), (63, 77), (63, 59), (94, 53), (115, 57), (115, 70),
            (238, 56), (374, 104), (375, 121), (104, 159), (36, 130),
        ],
        [
            (545, 104), (675, 77), (675, 68), (698, 63), (723, 65), (723, 75),
            (864, 82), (864, 118), (821, 131), (544, 112),
        ],
        [
            (21, 540), (68, 460), (136, 469), (136, 453), (153, 449), (170, 452),
            (170, 477), (225, 488), (294, 554), (284, 563), (224, 501), (152, 600),
            (26, 577),
        ],
        [
            (588, 497), (644, 441), (674, 435), (674, 415), (687, 409), (703, 411),
            (703, 428), (765, 413), (835, 490), (712, 533), (644, 451), (592, 508),
        ],
        [
            (0, 853), (61, 842), (61, 827), (82, 822), (98, 825), (98, 835),
            (170, 822), (282, 879), (282, 888), (0, 934),
        ],
        [
            (656, 1445), (700, 1408), (803, 1384), (860, 1442), (754, 1468), (704, 1421),
            (661, 1452),
        ],
    ]

    var body: some View {
        Canvas { context, size in
            guard let image = VillageProductionArt.image(night ? "map-night" : "map-day")
                    ?? VillageProductionArt.image("map-day") else { return }
            var path = Path()
            for roof in Self.roofs {
                for (i, vertex) in roof.enumerated() {
                    let p = VillageMapLayout.point(VillageMapLayout.pixel(vertex.0, vertex.1), in: size)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
            }
            context.clip(to: path)
            context.draw(Image(uiImage: image).interpolation(.none), in: VillageMapLayout.imageRect(in: size))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct VillageWindowLights: View {
    let night: Bool
    private static let windows: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [
        (132, 199, 41),
        (230, 184, 47),
        (245, 262, 44),
        (576, 179, 25),
        (653, 261, 40),
        (712, 257, 39),
        (102, 627, 40),
        (251, 605, 22),
        (621, 544, 20),
        (767, 556, 45),
        (202, 952, 43),
        (85, 1093, 36),
        (242, 1076, 43),
        (755, 1496, 45),
        (799, 1476, 30),
        (298, 505, 24),
        (584, 480, 24),
        (162, 728, 24),
        (729, 685, 24),
        (556, 1026, 24),
        (218, 1549, 25),
        (393, 1555, 25),
    ]

    var body: some View {
        Canvas { context, size in
            guard night else { return }
            let scale = VillageMapLayout.imageRect(in: size).width / VillageMapLayout.sourceSize.width
            guard scale > 0 else { return }
            let gradient = Gradient(colors: [Color(red: 1, green: 0.79, blue: 0.34).opacity(0.20), .clear])
            for window in Self.windows {
                let center = VillageMapLayout.point(VillageMapLayout.pixel(window.x, window.y), in: size)
                let radius = window.radius * scale
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
                context.fill(Path(ellipseIn: rect), with: .radialGradient(
                    gradient, center: center, startRadius: 0, endRadius: radius))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
