import Foundation
import XCTest
@testable import SweatCaster

final class VillageStoryTests: XCTestCase {
    func testRealTiledMapRoutesStartAtDoorsAndStayInsideArtwork() throws {
        let source = ProcessInfo.processInfo.environment["VILLAGE_MAP_PATH"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("App/Assets/Village/layout/village.tmj")
        let data = try Data(contentsOf: source)
        let map = try VillageStageMap(data: data)
        XCTAssertEqual(map.aspect, 1150.0 / 1367.0, accuracy: 0.000001)
        for from in ["research", "video", "cafe", "sleep"] {
            for to in ["research", "video", "cafe", "sleep"] {
                let route = try XCTUnwrap(map.route(from: from, to: to))
                XCTAssertEqual(route.first, map.anchors[from])
                XCTAssertEqual(route.last, map.anchors[to])
                XCTAssertTrue(route.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
            }
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["width"] = 0
        XCTAssertThrowsError(try VillageStageMap(data: JSONSerialization.data(withJSONObject: object)))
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
    private func beat(_ text: String, clue: String? = nil) -> VillageStoryBeat {
        .init(text: text, tags: ["room:cafe", "speaker:1"] + (clue.map { ["clue:" + $0] } ?? []),
              choices: [.init(index: 0, text: "Fortsæt")], state: "{}")
    }
    func testEvidenceDoesNotDuplicateAndSceneAndCastSurviveReopen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VillageStoryRecord.Store(file: folder.appendingPathComponent("story.json"))
        let people = (0..<3).map { VillageStoryRecord.Resident(id: UUID(), name: "Beboer \($0)", figure: "luna", botID: nil) }
        var story = VillageStoryRecord(story: .missingFilm, cast: people, beat: beat("Start"))
        story.advance(to: beat("Filmen ligger i æsken", clue: "film"))
        story.advance(to: beat("Filmen ligger i æsken", clue: "film"))
        try store.save(story)
        let saved = try XCTUnwrap(store.load())
        XCTAssertEqual(saved, story)
        XCTAssertEqual(saved.evidence.count, 1)
        XCTAssertEqual(saved.cast, people)
        XCTAssertEqual(saved.beat.room, "cafe")
        XCTAssertEqual(saved.beat.speaker, 1)
        try store.remove(); XCTAssertNil(try store.load())
    }
    func testUnknownRoomAndSpeakerCannotIndexTheScene() {
        let value = VillageStoryBeat(text: "Hej", tags: ["room:unknown", "speaker:99"], choices: [], state: "{}")
        XCTAssertEqual(value.room, "video"); XCTAssertNil(value.speaker)
        XCTAssertTrue(value.finished)
    }
    func testRepeatedOrInvalidChoiceNumbersAreRejected() {
        let invalid = VillageStoryBeat(text: "Hej", tags: [], choices: [.init(index: 0, text: "A"), .init(index: 0, text: "B")], state: "{}")
        XCTAssertThrowsError(try invalid.validate())
    }
}
