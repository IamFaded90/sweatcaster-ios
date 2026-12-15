import Foundation
import XCTest
@testable import SweatCaster

final class VillageStageTests: XCTestCase {
    func testRealTiledMapRoutesStartAtDoorsAndStayInsideArtwork() throws {
        let source = ProcessInfo.processInfo.environment["VILLAGE_MAP_PATH"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.url(forResource: "village", withExtension: "tmj", subdirectory: "Village/layout")
            ?? Bundle.main.url(forResource: "village", withExtension: "tmj", subdirectory: "layout")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("App/Assets/Village/layout/village.tmj")
        let data = try Data(contentsOf: source)
        let map = try VillageStageMap(data: data)
        XCTAssertEqual(map.aspect, 864.0 / 1821.0, accuracy: 0.000001)
        let center = try XCTUnwrap(map.anchors["plaza"])
        XCTAssertEqual(center, CGPoint(x: 435.0 / 864.0, y: 688.0 / 1821.0))
        XCTAssertEqual(map.anchors["creator"], CGPoint(x: 436.0 / 864.0, y: 543.0 / 1821.0))
        for from in ["research", "video", "cafe", "sleep"] {
            for to in ["research", "video", "cafe", "sleep"] {
                let route = try XCTUnwrap(map.route(from: from, to: to))
                if from != to {
                    XCTAssertEqual(route.filter { $0 == center }.count, 1)
                    let inbound = try XCTUnwrap(map.route(from: to, to: from))
                    XCTAssertEqual(route, Array(inbound.reversed()))
                }
                XCTAssertEqual(route.first, map.anchors[from])
                XCTAssertEqual(route.last, map.anchors[to])
                XCTAssertTrue(route.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
            }
        }
        // Check the whole path between vertices, including both sides of the fountain.
        for (zone, path) in map.paths {
            XCTAssertGreaterThan(path.count, 2)
            for (a, b) in zip(path, path.dropFirst()) {
                for step in 0...10 {
                    let t = CGFloat(step) / 10
                    let x = (a.x + (b.x - a.x) * t) * 864
                    let y = (a.y + (b.y - a.y) * t) * 1821
                    XCTAssertGreaterThan(hypot((x - 436) / 84, (y - 560) / 44), 1, zone)
                    if zone == "cafe" {
                        if (880...976).contains(y) { XCTAssertLessThan(x, 470, "Stay west of the bridge") }
                        if (1070...1162).contains(y) { XCTAssertGreaterThan(x, 425, "Pass east of the chairs") }
                    }
                }
            }
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["width"] = 0
        XCTAssertThrowsError(try VillageStageMap(data: JSONSerialization.data(withJSONObject: object)))
    }

    func testCameraFillsPhoneAndCanReachEveryDestination() {
        for frame in [CGSize(width: 440, height: 956), CGSize(width: 375, height: 667),
                      CGSize(width: 956, height: 440), CGSize(width: 820, height: 1180)] {
            let world = VillageCamera.worldSize(for: frame)
            XCTAssertGreaterThanOrEqual(world.width + 0.0001, frame.width)
            XCTAssertGreaterThanOrEqual(world.height + 0.0001, frame.height)
            XCTAssertEqual(world.width / world.height, VillageMapLayout.aspect, accuracy: 0.00001)
            let targets = VillageZoneID.allCases.map { VillageMapLayout.building($0) } + [VillageMapLayout.creator, VillageMapLayout.cemetery]
            for target in targets {
                let point = VillageMapLayout.point(target, in: world)
                for zoom: CGFloat in [1, 1.8, 2.2] {
                    let center = CGSize(width: (world.width / 2 - point.x) * zoom,
                                        height: (world.height / 2 - point.y) * zoom)
                    let focus = VillageCamera.Focus(offset: center, zoom: zoom, frame: frame)
                    let pan = focus.offset(zoom: zoom, frame: frame)
                    XCTAssertLessThan(abs(pan.width - center.width), frame.width / 2)
                    XCTAssertLessThan(abs(pan.height - center.height), frame.height / 2)
                }
            }
        }
    }

    func testFollowCameraSurvivesRoomVisitAndRespondsToDragAtBoundary() throws {
        for frame in [CGSize(width: 440, height: 956), CGSize(width: 956, height: 440)] {
            let world = VillageCamera.worldSize(for: frame)
            let zoom: CGFloat = 1.8
            for point in [VillageMapLayout.plaza, VillageMapLayout.cemetery, CGPoint.zero] {
                let foot = VillageMapLayout.point(point, in: world)
                let focus = VillageMapLayout.following(foot, zoom: zoom, frame: frame)
                let restored = try XCTUnwrap(VillageCamera.Focus(rawValue: focus.rawValue))
                let pan = restored.offset(zoom: zoom, frame: frame)
                let wanted = CGSize(width: (world.width / 2 - foot.x) * zoom, height: (world.height / 2 - foot.y + 20) * zoom)
                let expected = VillageCamera.clampOffset(wanted, zoom: zoom, frame: frame, content: world)
                XCTAssertEqual(pan.width, expected.width, accuracy: 0.00001)
                XCTAssertEqual(pan.height, expected.height, accuracy: 0.00001)
                if point == .zero {
                    let moved = restored.offset(zoom: zoom, frame: frame, adding: CGSize(width: -24, height: -30))
                    XCTAssertEqual(moved.width, pan.width - 24, accuracy: 0.00001)
                    XCTAssertEqual(moved.height, pan.height - 30, accuracy: 0.00001)
                }
            }
        }
    }

    func testWalkInterpolatesAndRespectsPause() {
        let start = Date(timeIntervalSinceReferenceDate: 345)
        let walk = VillageStageGeometry.Walk(previous: nil, route: "cafe:sleep", progress: 0,
                                              date: start, duration: 4, active: true)
        XCTAssertEqual(walk.progress(at: start.addingTimeInterval(0.5)), 0.125, accuracy: 0.00001)
        let frozen = VillageStageGeometry.Walk(previous: walk, route: walk.route, progress: 0,
                                               date: start.addingTimeInterval(0.5), duration: 4, active: false)
        XCTAssertEqual(frozen.progress(at: start.addingTimeInterval(600)), 0.125, accuracy: 0.00001)
        let changed = VillageStageGeometry.Walk(previous: frozen, route: "sleep:video", progress: 0,
                                                date: start, duration: 4, active: true)
        XCTAssertEqual(changed.progress(at: start), 0)
    }

    func testLipCuesUsePlayheadAndCloseAtGapsAndEnd() {
        let cues = [SpeechLipCue(start: 0.2, end: 0.5, value: "D"), SpeechLipCue(start: 0.7, end: 1, value: "B")]
        XCTAssertEqual(SpeechLipCue.validated(cues), cues)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: 0), 0)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: 0.3), 1)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: 0.6), 0)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: 0.8), 0.2)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: 1), 0)
        XCTAssertEqual(SpeechLipCue.openness(in: cues, at: .nan), 0)
        XCTAssertTrue(SpeechLipCue.validated(cues.reversed()).isEmpty)
    }

    func testGameCleanupIsOptionalScopedAndRepeatable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let game = LegacyVillageGameData(directory: root)
        XCTAssertFalse(game.hasSavedGames)
        let residents = root.appendingPathComponent("residents.json")
        let data = Data("private".utf8)
        try data.write(to: residents)
        let old = root.appendingPathComponent("village-mystery.json")
        let newer = root.appendingPathComponent("village-story-v1.json")
        try data.write(to: old)
        XCTAssertTrue(game.hasSavedGames)
        try data.write(to: newer)
        XCTAssertTrue(game.hasSavedGames)
        XCTAssertEqual(try Data(contentsOf: old), data)
        XCTAssertEqual(try Data(contentsOf: newer), data)
        try game.deleteSavedGames()
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertFalse(fm.fileExists(atPath: newer.path))
        XCTAssertFalse(game.hasSavedGames)
        try fm.createDirectory(at: old, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: newer, withDestinationURL: residents)
        try game.deleteSavedGames()
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        XCTAssertTrue(fm.fileExists(atPath: newer.path))
        XCTAssertEqual(try Data(contentsOf: residents), data)
    }
}
